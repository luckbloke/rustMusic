//! ONNX Runtime 动态加载与推理封装（无 cargo 依赖、无静态链接）。
//!
//! 设计要点：
//! - 通过 `dlopen("libonnxruntime.so")` / `LoadLibraryA("onnxruntime.dll")` 在运行时加载，
//!   因此应用在没有 ORT 的机型上仍可正常启动，只是走 DSP 回退；
//! - ORT 的 C API 是一张「函数指针表」(`OrtApi`)，纯指针、按版本只追加不改序，
//!   所以这里按序号取函数，字段序号由 `third_party/onnxruntime_c_api.h`（1.17.1）解析得到；
//! - 只暴露本项目需要的最小集合：建环境、建会话、造张量、跑推理、读输出。
//!
//! 为什么不用 `ort` crate：它需要 bindgen/libclang 或预编译二进制，
//! 在 Android 交叉编译链上会引入额外失败面；手写这张表只有 ~200 行且完全可控。

use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::sync::OnceLock;

// ---- OrtApi 字段序号（顺序见 onnxruntime_c_api.h 的 struct OrtApi）----
const IDX_CREATE_ENV: usize = 3;
const IDX_CREATE_SESSION: usize = 7;
const IDX_RUN: usize = 9;
const IDX_CREATE_SESSION_OPTIONS: usize = 10;
const IDX_SET_GRAPH_OPT: usize = 23;
const IDX_SET_INTRA_THREADS: usize = 24;
// `SessionOptionsAppendExecutionProvider`：OrtApi 结构体开头有 3 个普通字段
// （CreateStatus/GetErrorCode/GetErrorMessage），所以序号 = 3 + ORT_API2_STATUS 计数。
// 用 `awk` 数过：它是 struct OrtApi 里第 190 个 ORT_API2_STATUS → 3 + 189 = 192。
const IDX_APPEND_EP: usize = 192;
const IDX_SESSION_INPUT_COUNT: usize = 30;
const IDX_SESSION_OUTPUT_COUNT: usize = 31;
const IDX_SESSION_INPUT_NAME: usize = 36;
const IDX_SESSION_OUTPUT_NAME: usize = 37;
const IDX_SESSION_INPUT_TYPE_INFO: usize = 33;
const IDX_SESSION_OUTPUT_TYPE_INFO: usize = 34;
const IDX_CAST_TYPE_INFO_TO_TENSOR: usize = 55;
const IDX_RELEASE_TYPE_INFO: usize = 98;
const IDX_CREATE_TENSOR_WITH_DATA: usize = 49;
const IDX_GET_TENSOR_MUTABLE_DATA: usize = 51;
const IDX_GET_TENSOR_ELEMENT_TYPE: usize = 60;
const IDX_GET_DIMENSIONS_COUNT: usize = 61;
const IDX_GET_DIMENSIONS: usize = 62;
const IDX_GET_TENSOR_SHAPE_ELEMENT_COUNT: usize = 64;
const IDX_GET_TENSOR_TYPE_AND_SHAPE: usize = 65;
const IDX_CREATE_CPU_MEMORY_INFO: usize = 69;
const IDX_ALLOCATOR_FREE: usize = 76;
const IDX_GET_ALLOCATOR_WITH_DEFAULT_OPTIONS: usize = 78;
// 环境对象与进程同生命周期，故意不释放（多线程共享）。
#[allow(dead_code)]
const IDX_RELEASE_ENV: usize = 92;
const IDX_RELEASE_STATUS: usize = 93;
const IDX_RELEASE_MEMORY_INFO: usize = 94;
const IDX_RELEASE_SESSION: usize = 95;
const IDX_RELEASE_VALUE: usize = 96;
const IDX_RELEASE_TENSOR_TYPE_AND_SHAPE_INFO: usize = 99;
const IDX_RELEASE_SESSION_OPTIONS: usize = 100;

const ORT_API_VERSION: u32 = 17;
/// 最低可接受的 API 版本：更老的表结构里我们用到的字段序号是一致的。
const ORT_MIN_API_VERSION: u32 = 13;

const ORT_LOGGING_LEVEL_WARNING: c_int = 2;
const ORT_ENABLE_ALL: c_int = 99;
const ORT_ARENA_ALLOCATOR: c_int = 1;
const ORT_MEM_TYPE_DEFAULT: c_int = 0;

pub const DTYPE_F32: i32 = 1;
pub const DTYPE_U8: i32 = 2;
pub const DTYPE_I64: i32 = 7;
pub const DTYPE_BOOL: i32 = 9;
pub const DTYPE_F16: i32 = 10;

/// IEEE 754 binary16 → binary32。只用于把 fp16 张量搬进 f32 管线。
fn f16_to_f32(h: u16) -> f32 {
    let sign = u32::from((h >> 15) & 1) << 31;
    let exp = u32::from((h >> 10) & 0x1f);
    let mant = u32::from(h & 0x03ff);
    let bits = if exp == 0 {
        if mant == 0 {
            sign
        } else {
            // 次正规数：规格化到 f32 的指数范围
            let mut e = 127i32 - 15 + 1;
            let mut m = mant;
            while m & 0x0400 == 0 {
                m <<= 1;
                e -= 1;
            }
            sign | ((e as u32) << 23) | ((m & 0x03ff) << 13)
        }
    } else if exp == 0x1f {
        sign | 0x7f80_0000 | (mant << 13)
    } else {
        sign | ((exp + 127 - 15) << 23) | (mant << 13)
    };
    f32::from_bits(bits)
}

type Status = *mut c_void;
type OrtEnv = *mut c_void;
type OrtSession = *mut c_void;
type OrtSessionOptions = *mut c_void;
type OrtValue = *mut c_void;
type OrtMemoryInfo = *mut c_void;
type OrtAllocator = *mut c_void;
type OrtTensorTypeAndShapeInfo = *mut c_void;

// ---- 平台动态库加载 ----
#[cfg(unix)]
#[link(name = "dl")]
extern "C" {
    fn dlopen(filename: *const c_char, flag: c_int) -> *mut c_void;
    fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
}

#[cfg(windows)]
#[link(name = "kernel32")]
extern "system" {
    fn LoadLibraryA(name: *const u8) -> *mut c_void;
    fn GetProcAddress(module: *mut c_void, name: *const u8) -> *mut c_void;
}

#[cfg(unix)]
const RTLD_NOW_LOCAL: c_int = 2; // RTLD_NOW | RTLD_LOCAL

fn open_library(name: &str) -> Option<*mut c_void> {
    #[cfg(unix)]
    {
        let c_name = CString::new(name).ok()?;
        unsafe {
            let h = dlopen(c_name.as_ptr(), RTLD_NOW_LOCAL);
            if h.is_null() {
                None
            } else {
                Some(h)
            }
        }
    }
    #[cfg(windows)]
    {
        unsafe {
            let mut bytes = name.as_bytes().to_vec();
            bytes.push(0);
            let h = LoadLibraryA(bytes.as_ptr());
            if h.is_null() {
                None
            } else {
                Some(h)
            }
        }
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = name;
        None
    }
}

fn resolve_symbol(handle: *mut c_void, name: &str) -> Option<*mut c_void> {
    #[cfg(unix)]
    unsafe {
        let c_name = CString::new(name).ok()?;
        let p = dlsym(handle, c_name.as_ptr());
        if p.is_null() {
            None
        } else {
            Some(p)
        }
    }
    #[cfg(windows)]
    unsafe {
        let mut bytes = name.as_bytes().to_vec();
        bytes.push(0);
        let p = GetProcAddress(handle, bytes.as_ptr());
        if p.is_null() {
            None
        } else {
            Some(p)
        }
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = (handle, name);
        None
    }
}

/// 加载到的 ORT API 表。
pub struct Api {
    table: *const *const c_void,
    pub version: String,
}

// 函数指针表本身在进程生命周期内只读，可以跨线程共享。
unsafe impl Send for Api {}
unsafe impl Sync for Api {}

impl Api {
    #[inline]
    fn f<T: Copy>(&self, index: usize) -> T {
        unsafe {
            let p = *self.table.add(index);
            std::mem::transmute_copy::<*const c_void, T>(&p)
        }
    }

    fn err(&self, status: Status) -> String {
        if status.is_null() {
            return String::new();
        }
        unsafe {
            let get_message: extern "C" fn(Status) -> *const c_char = self.f(2);
            let msg_ptr = get_message(status);
            let text = if msg_ptr.is_null() {
                "unknown ort error".to_string()
            } else {
                CStr::from_ptr(msg_ptr).to_string_lossy().to_string()
            };
            let release: extern "C" fn(Status) = self.f(IDX_RELEASE_STATUS);
            release(status);
            text
        }
    }

    fn check(&self, status: Status) -> Result<(), String> {
        if status.is_null() {
            Ok(())
        } else {
            Err(self.err(status))
        }
    }
}

type GetApiBaseFn = extern "C" fn() -> *const *const c_void;

/// 候选库文件名。环境变量可用于宿主自检（例如指向 pip 附带的 onnxruntime.dll）。
fn candidate_libraries(extra: Option<&str>) -> Vec<String> {
    let mut out = Vec::new();
    if let Some(p) = extra {
        let p = p.trim();
        if !p.is_empty() {
            out.push(p.to_string());
        }
    }
    if let Ok(env) = std::env::var("SHENGLAN_ORT_PATH") {
        if !env.trim().is_empty() {
            out.push(env.trim().to_string());
        }
    }
    #[cfg(windows)]
    {
        out.push("onnxruntime.dll".to_string());
    }
    #[cfg(target_os = "android")]
    {
        out.push("libonnxruntime.so".to_string());
        out.push("libonnxruntime_dynamic.so".to_string());
    }
    #[cfg(all(unix, not(target_os = "android")))]
    {
        out.push("libonnxruntime.so".to_string());
    }
    out
}

fn load_api(extra: Option<&str>) -> Option<Api> {
    for name in candidate_libraries(extra) {
        let Some(handle) = open_library(&name) else {
            continue;
        };
        let Some(sym) = resolve_symbol(handle, "OrtGetApiBase") else {
            continue;
        };
        let get_base: GetApiBaseFn = unsafe { std::mem::transmute(sym) };
        let base = get_base();
        if base.is_null() {
            continue;
        }
        // OrtApiBase { GetApi(version), GetVersionString() }
        let get_api: extern "C" fn(u32) -> *const *const c_void = unsafe {
            let p = *base;
            std::mem::transmute_copy::<*const c_void, _>(&p)
        };
        let get_version: extern "C" fn() -> *const c_char = unsafe {
            let p = *base.add(1);
            std::mem::transmute_copy::<*const c_void, _>(&p)
        };
        let mut table: *const *const c_void = std::ptr::null();
        let mut used = 0u32;
        let mut v = ORT_API_VERSION;
        while v >= ORT_MIN_API_VERSION {
            table = get_api(v);
            if !table.is_null() {
                used = v;
                break;
            }
            v -= 1;
        }
        if table.is_null() {
            continue;
        }
        let ver_ptr = get_version();
        let ver = if ver_ptr.is_null() {
            format!("api {used}")
        } else {
            unsafe { CStr::from_ptr(ver_ptr).to_string_lossy().to_string() }
        };
        return Some(Api { table, version: ver });
    }
    None
}

/// 进程级单例（加载一次，失败也缓存，避免反复尝试）。
static API: OnceLock<Option<Api>> = OnceLock::new();

pub fn api() -> Option<&'static Api> {
    API.get_or_init(|| load_api(None)).as_ref()
}

/// 指定库路径的探测，用于设置页显示「为什么不可用」。
pub fn probe_with(path: Option<&str>) -> Result<String, String> {
    match load_api(path) {
        Some(api) => Ok(api.version.clone()),
        None => Err(format!(
            "未找到可用的 ONNX Runtime（尝试过 {}）",
            candidate_libraries(path).join(", ")
        )),
    }
}

fn env_handle(api: &Api) -> Result<OrtEnv, String> {
    static ENV: OnceLock<usize> = OnceLock::new();
    let stored = ENV.get_or_init(|| {
        let create_env: extern "C" fn(c_int, *const c_char, *mut OrtEnv) -> Status =
            api.f(IDX_CREATE_ENV);
        let logid = CString::new("shenglan").unwrap();
        let mut env: OrtEnv = std::ptr::null_mut();
        let status = create_env(ORT_LOGGING_LEVEL_WARNING, logid.as_ptr(), &mut env);
        if status.is_null() && !env.is_null() {
            env as usize
        } else {
            let _ = api.err(status);
            0
        }
    });
    if *stored == 0 {
        Err("创建 ONNX Runtime 环境失败".to_string())
    } else {
        Ok(*stored as OrtEnv)
    }
}

/// 输入/输出张量。
pub struct Tensor {
    pub name: String,
    pub dtype: i32,
    pub shape: Vec<i64>,
    pub f32_data: Vec<f32>,
    pub i64_data: Vec<i64>,
    /// f16 以原始位模式保存，发送给 ORT 前不需要二次转换。
    pub f16_data: Vec<u16>,
    /// bool / uint8 张量（例如 diffusion 的 `x_mask`）。
    pub u8_data: Vec<u8>,
}

impl Tensor {
    pub fn f32(name: &str, shape: Vec<i64>, data: Vec<f32>) -> Self {
        Self {
            name: name.to_string(),
            dtype: DTYPE_F32,
            shape,
            f32_data: data,
            i64_data: Vec::new(),
            f16_data: Vec::new(),
            u8_data: Vec::new(),
        }
    }

    pub fn i64(name: &str, shape: Vec<i64>, data: Vec<i64>) -> Self {
        Self {
            name: name.to_string(),
            dtype: DTYPE_I64,
            shape,
            f32_data: Vec::new(),
            i64_data: data,
            f16_data: Vec::new(),
            u8_data: Vec::new(),
        }
    }

    pub fn f16(name: &str, shape: Vec<i64>, data: Vec<u16>) -> Self {
        Self {
            name: name.to_string(),
            dtype: DTYPE_F16,
            shape,
            f32_data: Vec::new(),
            i64_data: Vec::new(),
            f16_data: data,
            u8_data: Vec::new(),
        }
    }

    pub fn bool8(name: &str, shape: Vec<i64>, data: Vec<u8>) -> Self {
        Self {
            name: name.to_string(),
            dtype: DTYPE_BOOL,
            shape,
            f32_data: Vec::new(),
            i64_data: Vec::new(),
            f16_data: Vec::new(),
            u8_data: data,
        }
    }

    fn len(&self) -> usize {
        self.shape.iter().product::<i64>().max(0) as usize
    }

    fn byte_len(&self) -> usize {
        let n = self.len();
        match self.dtype {
            DTYPE_I64 => n * std::mem::size_of::<i64>(),
            DTYPE_F16 => n * std::mem::size_of::<u16>(),
            DTYPE_BOOL | DTYPE_U8 => n,
            _ => n * std::mem::size_of::<f32>(),
        }
    }

    fn data_ptr(&mut self) -> *mut c_void {
        match self.dtype {
            DTYPE_I64 => self.i64_data.as_mut_ptr() as *mut c_void,
            DTYPE_F16 => self.f16_data.as_mut_ptr() as *mut c_void,
            DTYPE_BOOL | DTYPE_U8 => self.u8_data.as_mut_ptr() as *mut c_void,
            _ => self.f32_data.as_mut_ptr() as *mut c_void,
        }
    }
}

/// f32 → IEEE 754 binary16（round-to-nearest-even），用于把 f32 管线喂给 fp16 图。
pub fn f16_from_f32(v: f32) -> u16 {
    let bits = v.to_bits();
    let sign = ((bits >> 16) & 0x8000) as u16;
    let raw_exp = ((bits >> 23) & 0xff) as i32;
    let mant = bits & 0x007f_ffff;
    if raw_exp == 0xff {
        return sign | 0x7c00 | if mant != 0 { 0x0200 } else { 0 };
    }
    let exp = raw_exp - 127 + 15;
    if exp >= 0x1f {
        return sign | 0x7c00;
    }
    if exp <= 0 {
        if exp < -10 {
            return sign;
        }
        let m = (mant | 0x0080_0000) >> (1 - exp);
        let mut out = (m >> 13) as u16;
        if m & 0x1000 != 0 {
            out += 1;
        }
        return sign | out;
    }
    let mut out = ((exp as u16) << 10) | (mant >> 13) as u16;
    if mant & 0x1000 != 0 {
        out += 1; // 进位会自然进入指数位
    }
    sign | out
}

/// 一次推理返回的一张输出张量（统一转成 f32）。
#[derive(Debug, Clone)]
pub struct Output {
    pub name: String,
    pub data: Vec<f32>,
    pub dims: Vec<i64>,
    pub dtype: i32,
}

/// 一个已加载的会话。
pub struct Session {
    api: &'static Api,
    session: OrtSession,
    pub inputs: Vec<String>,
    pub outputs: Vec<String>,
    /// 每个输入的元素类型（ORT 的 TensorProto 枚举，如 1=f32 / 7=i64 / 10=f16）。
    pub input_dtypes: Vec<i32>,
    /// 每个输入的形状；动态维为 -1 或 0。
    pub input_shapes: Vec<Vec<i64>>,
    /// 每个输出的元素类型。
    pub output_dtypes: Vec<i32>,
    /// 实际生效的执行方式：`"XNNPACK"` / `"NNAPI"` / `"CPU"`（含回退原因）。
    pub ep: String,
}

// ORT 会话本身支持并发 `Run`，这里只读共享故可跨线程。
unsafe impl Send for Session {}
unsafe impl Sync for Session {}

/// 真机加速执行提供器（Execution Provider）。
///
/// `auto` 会依次尝试 XNNPACK → NNAPI → 纯 CPU（会话创建失败就自动回退）：
/// - XNNPACK 是 CPU 内核优化（ARM 上通常明显提速、几乎无副作用），放第一；
/// - NNAPI 走 NPU/DSP，但对动态形状的 VITS 类模型算子覆盖不全，整会话可能建不起来，
///   所以放在第二；失败也不影响可用性。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Accel {
    Auto,
    Xnnpack,
    Nnapi,
    Cpu,
}

impl Accel {
    /// 解析 `model.json` 的 `onnx.accel` 字段；未知值按 `auto` 处理。
    pub fn parse(s: &str) -> Self {
        match s.trim().to_ascii_lowercase().as_str() {
            "xnnpack" => Self::Xnnpack,
            "nnapi" => Self::Nnapi,
            "cpu" | "none" | "off" => Self::Cpu,
            _ => Self::Auto,
        }
    }

    /// 按优先级排列的 EP 名（空 = 直接用默认 CPU）。
    fn candidates(self) -> &'static [&'static str] {
        match self {
            Self::Auto => &["XNNPACK", "NNAPI"],
            Self::Xnnpack => &["XNNPACK"],
            Self::Nnapi => &["NNAPI"],
            Self::Cpu => &[],
        }
    }
}

/// 各 EP 的 provider options（键值都按 ORT C API 传 `char*` 数组）。
fn ep_options(name: &str, threads: usize) -> Vec<(&'static str, String)> {
    match name {
        // XNNPACK 继承会话的线程预算，别放开否则小核会被吃满。
        "XNNPACK" => vec![("intra_op_num_threads", threads.clamp(1, 4).to_string())],
        // fp16 让 NPU/DSP 路径可用；VITS 输出对 fp16 不敏感（后端还会归一电平）。
        "NNAPI" => vec![("use_fp16", "1".to_string())],
        _ => Vec::new(),
    }
}

/// 读取某个输入/输出的元素类型与形状。
fn tensor_type_of(
    api: &Api,
    session: OrtSession,
    index: usize,
    input: bool,
) -> Result<(i32, Vec<i64>), String> {
    let get_info: extern "C" fn(OrtSession, usize, *mut *mut c_void) -> Status = api.f(if input {
        IDX_SESSION_INPUT_TYPE_INFO
    } else {
        IDX_SESSION_OUTPUT_TYPE_INFO
    });
    let cast: extern "C" fn(*mut c_void, *mut *mut c_void) -> Status = api.f(IDX_CAST_TYPE_INFO_TO_TENSOR);
    let release_ti: extern "C" fn(*mut c_void) = api.f(IDX_RELEASE_TYPE_INFO);
    let mut info: *mut c_void = std::ptr::null_mut();
    let status = get_info(session, index, &mut info);
    if !status.is_null() || info.is_null() {
        return Err(api.err(status));
    }
    let mut tensor: *mut c_void = std::ptr::null_mut();
    let status = cast(info, &mut tensor);
    if !status.is_null() || tensor.is_null() {
        let e = api.err(status);
        release_ti(info);
        return Err(e);
    }
    let get_elem: extern "C" fn(*mut c_void, *mut c_int) -> Status =
        api.f(IDX_GET_TENSOR_ELEMENT_TYPE);
    let get_rank: extern "C" fn(*mut c_void, *mut usize) -> Status = api.f(IDX_GET_DIMENSIONS_COUNT);
    let get_dims: extern "C" fn(*mut c_void, *mut i64, usize) -> Status = api.f(IDX_GET_DIMENSIONS);
    let mut elem: c_int = 0;
    let _ = api.check(get_elem(tensor, &mut elem));
    let mut rank: usize = 0;
    let _ = api.check(get_rank(tensor, &mut rank));
    let mut dims = vec![0i64; rank];
    if rank > 0 {
        let _ = api.check(get_dims(tensor, dims.as_mut_ptr(), rank));
    }
    // tensor 指向 type_info 内部，只需释放 type_info。
    release_ti(info);
    Ok((elem, dims))
}

impl Session {
    pub fn load(model_path: &str, threads: usize) -> Result<Self, String> {
        Self::load_accel(model_path, threads, Accel::Auto)
    }

    /// 带加速 EP 的加载。任何 EP 建会话失败都会静默回退到纯 CPU，
    /// 返回的 `Session.ep` 记录实际生效的执行方式（`"XNNPACK"` / `"NNAPI"` / `"CPU"`）。
    pub fn load_accel(model_path: &str, threads: usize, accel: Accel) -> Result<Self, String> {
        let api = api().ok_or_else(|| "ONNX Runtime 不可用".to_string())?;
        let env = env_handle(api)?;
        let create_options: extern "C" fn(*mut OrtSessionOptions) -> Status =
            api.f(IDX_CREATE_SESSION_OPTIONS);
        let release_options: extern "C" fn(OrtSessionOptions) = api.f(IDX_RELEASE_SESSION_OPTIONS);
        let append_ep: extern "C" fn(
            OrtSessionOptions,
            *const c_char,
            *const *const c_char,
            *const *const c_char,
            usize,
        ) -> Status = api.f(IDX_APPEND_EP);
        let set_graph: extern "C" fn(OrtSessionOptions, c_int) -> Status = api.f(IDX_SET_GRAPH_OPT);
        let set_threads: extern "C" fn(OrtSessionOptions, c_int) -> Status =
            api.f(IDX_SET_INTRA_THREADS);

        // Windows 上 ORTCHAR_T 是 wchar_t（UTF-16），其它平台是 char。
        #[cfg(windows)]
        let model_path: Vec<u16> = model_path
            .encode_utf16()
            .chain(std::iter::once(0))
            .collect();
        #[cfg(not(windows))]
        let model_path: Vec<u8> = CString::new(model_path)
            .map_err(|_| "模型路径含非法字符".to_string())?
            .into_bytes_with_nul();
        let create_session: extern "C" fn(
            OrtEnv,
            *const c_void,
            OrtSessionOptions,
            *mut OrtSession,
        ) -> Status = api.f(IDX_CREATE_SESSION);

        // 建一次会话；`ep` 为 None 表示纯 CPU。每次都重建 options，失败可整体重来。
        let attempt = |ep: Option<(&str, Vec<(&'static str, String)>)>| -> Result<OrtSession, String> {
            let mut options: OrtSessionOptions = std::ptr::null_mut();
            api.check(create_options(&mut options))?;
            let _ = api.check(set_graph(options, ORT_ENABLE_ALL));
            let _ = api.check(set_threads(options, threads.clamp(1, 4) as c_int));
            if let Some((name, opts)) = ep {
                let name_c = CString::new(name).unwrap();
                let keys: Vec<CString> = opts
                    .iter()
                    .map(|(k, _)| CString::new(*k).unwrap())
                    .collect();
                let vals: Vec<CString> = opts
                    .iter()
                    .map(|(_, v)| CString::new(v.as_str()).unwrap())
                    .collect();
                let key_ptrs: Vec<*const c_char> = keys.iter().map(|k| k.as_ptr()).collect();
                let val_ptrs: Vec<*const c_char> = vals.iter().map(|v| v.as_ptr()).collect();
                let status = append_ep(
                    options,
                    name_c.as_ptr(),
                    key_ptrs.as_ptr(),
                    val_ptrs.as_ptr(),
                    keys.len(),
                );
                if !status.is_null() {
                    let msg = api.err(status);
                    release_options(options);
                    return Err(format!("附加 {name} EP 失败：{msg}"));
                }
            }
            let mut session: OrtSession = std::ptr::null_mut();
            let status = create_session(
                env,
                model_path.as_ptr() as *const c_void,
                options,
                &mut session,
            );
            release_options(options);
            if !status.is_null() {
                return Err(api.err(status));
            }
            if session.is_null() {
                return Err("ONNX 会话创建为空".to_string());
            }
            Ok(session)
        };

        // 依次尝试加速 EP，全部失败回退纯 CPU；`ep` 记录实际生效的执行方式。
        let mut used_ep = String::new();
        let mut fallback_note = String::new();
        let mut session: Option<OrtSession> = None;
        for name in accel.candidates() {
            match attempt(Some((name, ep_options(name, threads)))) {
                Ok(s) => {
                    session = Some(s);
                    used_ep = name.to_string();
                    break;
                }
                Err(e) => fallback_note = format!("{name} 不可用（{e}）"),
            }
        }
        if session.is_none() {
            session = Some(attempt(None)?);
        }
        if used_ep.is_empty() {
            used_ep = if fallback_note.is_empty() {
                "CPU".to_string()
            } else {
                format!("CPU（{fallback_note}）")
            };
        }
        let session = session.expect("上面已经保证 session 非空");

        let count_in: extern "C" fn(OrtSession, *mut usize) -> Status = api.f(IDX_SESSION_INPUT_COUNT);
        let count_out: extern "C" fn(OrtSession, *mut usize) -> Status = api.f(IDX_SESSION_OUTPUT_COUNT);
        let name_in: extern "C" fn(OrtSession, usize, OrtAllocator, *mut *mut c_char) -> Status =
            api.f(IDX_SESSION_INPUT_NAME);
        let name_out: extern "C" fn(OrtSession, usize, OrtAllocator, *mut *mut c_char) -> Status =
            api.f(IDX_SESSION_OUTPUT_NAME);
        let get_allocator: extern "C" fn(*mut OrtAllocator) -> Status =
            api.f(IDX_GET_ALLOCATOR_WITH_DEFAULT_OPTIONS);
        let mut allocator: OrtAllocator = std::ptr::null_mut();
        let _ = api.check(get_allocator(&mut allocator));
        let alloc_free: extern "C" fn(OrtAllocator, *mut c_void) -> Status = api.f(IDX_ALLOCATOR_FREE);

        let mut inputs = Vec::new();
        let mut n: usize = 0;
        if !allocator.is_null() {
            let _ = api.check(count_in(session, &mut n));
            for i in 0..n {
                let mut ptr: *mut c_char = std::ptr::null_mut();
                if name_in(session, i, allocator, &mut ptr).is_null() && !ptr.is_null() {
                    inputs.push(unsafe { CStr::from_ptr(ptr) }.to_string_lossy().to_string());
                    let _ = alloc_free(allocator, ptr as *mut c_void);
                }
            }
        }
        let mut outputs = Vec::new();
        n = 0;
        if !allocator.is_null() {
            let _ = api.check(count_out(session, &mut n));
            for i in 0..n {
                let mut ptr: *mut c_char = std::ptr::null_mut();
                if name_out(session, i, allocator, &mut ptr).is_null() && !ptr.is_null() {
                    outputs.push(unsafe { CStr::from_ptr(ptr) }.to_string_lossy().to_string());
                    let _ = alloc_free(allocator, ptr as *mut c_void);
                }
            }
        }

        let input_count = inputs.len();
        let mut input_dtypes = Vec::with_capacity(input_count);
        let mut input_shapes = Vec::with_capacity(input_count);
        for i in 0..input_count {
            match tensor_type_of(api, session, i, true) {
                Ok((dtype, dims)) => {
                    input_dtypes.push(dtype);
                    input_shapes.push(dims);
                }
                Err(_) => {
                    input_dtypes.push(DTYPE_F32);
                    input_shapes.push(Vec::new());
                }
            }
        }
        let mut output_dtypes = Vec::with_capacity(outputs.len());
        for i in 0..outputs.len() {
            output_dtypes.push(
                tensor_type_of(api, session, i, false)
                    .map(|(dtype, _)| dtype)
                    .unwrap_or(DTYPE_F32),
            );
        }

        Ok(Self {
            api,
            session,
            inputs,
            outputs,
            input_dtypes,
            input_shapes,
            output_dtypes,
            ep: used_ep,
        })
    }

    /// 跑一次推理，返回第一个输出张量的 f32 数据与形状。
    pub fn run(&self, inputs: &mut [Tensor]) -> Result<(Vec<f32>, Vec<i64>), String> {
        let mut outs = self.run_all(inputs, None)?;
        if outs.is_empty() {
            return Err("推理输出为空".to_string());
        }
        let first = outs.remove(0);
        Ok((first.data, first.dims))
    }

    /// 跑一次推理，返回全部（或 `wanted` 指定的）输出，统一转成 f32。
    ///
    /// 支持 f32 / f16 / int64 / bool 输入与 f32 / f16 输出，供 SoulX 的多图管线使用。
    pub fn run_all(&self, inputs: &mut [Tensor], wanted: Option<&[String]>) -> Result<Vec<Output>, String> {
        let api = self.api;
        let create_mem: extern "C" fn(c_int, c_int, *mut OrtMemoryInfo) -> Status =
            api.f(IDX_CREATE_CPU_MEMORY_INFO);
        let mut mem_info: OrtMemoryInfo = std::ptr::null_mut();
        api.check(create_mem(ORT_ARENA_ALLOCATOR, ORT_MEM_TYPE_DEFAULT, &mut mem_info))?;
        let release_mem: extern "C" fn(OrtMemoryInfo) = api.f(IDX_RELEASE_MEMORY_INFO);

        let create_tensor: extern "C" fn(
            OrtMemoryInfo,
            *mut c_void,
            usize,
            *const i64,
            usize,
            i32,
            *mut OrtValue,
        ) -> Status = api.f(IDX_CREATE_TENSOR_WITH_DATA);
        let release_value: extern "C" fn(OrtValue) = api.f(IDX_RELEASE_VALUE);

        let mut values: Vec<OrtValue> = Vec::new();
        let mut names: Vec<CString> = Vec::new();
        let mut error: Option<String> = None;

        for t in inputs.iter_mut() {
            let byte_len = t.byte_len();
            let data_ptr = t.data_ptr();
            let mut value: OrtValue = std::ptr::null_mut();
            let status = create_tensor(
                mem_info,
                data_ptr,
                byte_len,
                t.shape.as_ptr(),
                t.shape.len(),
                t.dtype,
                &mut value,
            );
            if !status.is_null() || value.is_null() {
                error = Some(api.err(status));
                break;
            }
            values.push(value);
            names.push(CString::new(t.name.as_str()).unwrap_or_else(|_| CString::new("x").unwrap()));
        }
        release_mem(mem_info);
        if let Some(e) = error {
            for v in values {
                release_value(v);
            }
            return Err(e);
        }

        let name_ptrs: Vec<*const c_char> = names.iter().map(|n| n.as_ptr()).collect();
        let out_list: Vec<String> = wanted
            .map(|w| w.to_vec())
            .unwrap_or_else(|| self.outputs.clone());
        if out_list.is_empty() {
            for v in values {
                release_value(v);
            }
            return Err("模型没有输出".to_string());
        }
        let out_cs: Vec<CString> = out_list
            .iter()
            .map(|n| CString::new(n.as_str()).unwrap_or_else(|_| CString::new("y").unwrap()))
            .collect();
        let out_name_ptrs: Vec<*const c_char> = out_cs.iter().map(|n| n.as_ptr()).collect();
        let mut outputs: Vec<OrtValue> = vec![std::ptr::null_mut(); out_cs.len()];
        let run: extern "C" fn(
            OrtSession,
            *const c_void,
            *const *const c_char,
            *const OrtValue,
            usize,
            *const *const c_char,
            usize,
            *mut OrtValue,
        ) -> Status = api.f(IDX_RUN);
        let status = run(
            self.session,
            std::ptr::null(),
            name_ptrs.as_ptr(),
            values.as_ptr(),
            values.len(),
            out_name_ptrs.as_ptr(),
            out_cs.len(),
            outputs.as_mut_ptr(),
        );
        for v in values {
            release_value(v);
        }
        if !status.is_null() {
            return Err(api.err(status));
        }

        // 读取形状与类型
        let get_info: extern "C" fn(OrtValue, *mut OrtTensorTypeAndShapeInfo) -> Status =
            api.f(IDX_GET_TENSOR_TYPE_AND_SHAPE);
        let get_dims: extern "C" fn(OrtTensorTypeAndShapeInfo, *mut i64, usize) -> Status =
            api.f(IDX_GET_DIMENSIONS);
        let get_dims_count: extern "C" fn(OrtTensorTypeAndShapeInfo, *mut usize) -> Status =
            api.f(IDX_GET_DIMENSIONS_COUNT);
        let get_elem_type: extern "C" fn(OrtTensorTypeAndShapeInfo, *mut c_int) -> Status =
            api.f(IDX_GET_TENSOR_ELEMENT_TYPE);
        let get_count: extern "C" fn(OrtTensorTypeAndShapeInfo, *mut usize) -> Status =
            api.f(IDX_GET_TENSOR_SHAPE_ELEMENT_COUNT);
        let get_data: extern "C" fn(OrtValue, *mut *mut c_void) -> Status =
            api.f(IDX_GET_TENSOR_MUTABLE_DATA);
        let release_info: extern "C" fn(OrtTensorTypeAndShapeInfo) =
            api.f(IDX_RELEASE_TENSOR_TYPE_AND_SHAPE_INFO);

        let mut result = Vec::with_capacity(outputs.len());
        for (i, output) in outputs.into_iter().enumerate() {
            if output.is_null() {
                return Err("推理输出为空".to_string());
            }
            let mut info: OrtTensorTypeAndShapeInfo = std::ptr::null_mut();
            let status = get_info(output, &mut info);
            if !status.is_null() || info.is_null() {
                let e = api.err(status);
                release_value(output);
                return Err(e);
            }
            let mut elem_type: c_int = 0;
            let _ = api.check(get_elem_type(info, &mut elem_type));
            let mut count: usize = 0;
            let _ = api.check(get_count(info, &mut count));
            let mut rank: usize = 0;
            let _ = api.check(get_dims_count(info, &mut rank));
            let mut dims = vec![0i64; rank];
            if rank > 0 {
                let _ = api.check(get_dims(info, dims.as_mut_ptr(), rank));
            }
            release_info(info);

            let mut data_ptr: *mut c_void = std::ptr::null_mut();
            let status = get_data(output, &mut data_ptr);
            if !status.is_null() || (data_ptr.is_null() && count > 0) {
                let e = api.err(status);
                release_value(output);
                return Err(e);
            }
            let data = unsafe {
                match elem_type {
                    DTYPE_F32 => std::slice::from_raw_parts(data_ptr as *const f32, count).to_vec(),
                    DTYPE_F16 => std::slice::from_raw_parts(data_ptr as *const u16, count)
                        .iter()
                        .map(|h| f16_to_f32(*h))
                        .collect(),
                    DTYPE_BOOL | DTYPE_U8 => {
                        std::slice::from_raw_parts(data_ptr as *const u8, count)
                            .iter()
                            .map(|v| f32::from(*v))
                            .collect()
                    }
                    DTYPE_I64 => std::slice::from_raw_parts(data_ptr as *const i64, count)
                        .iter()
                        .map(|v| *v as f32)
                        .collect(),
                    other => {
                        release_value(output);
                        return Err(format!("输出张量类型 {other} 不受支持"));
                    }
                }
            };
            release_value(output);
            result.push(Output {
                name: out_list[i].clone(),
                data,
                dims,
                dtype: elem_type,
            });
        }
        Ok(result)
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        let release: extern "C" fn(OrtSession) = self.api.f(IDX_RELEASE_SESSION);
        if !self.session.is_null() {
            release(self.session);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_library_is_reported_not_panicking() {
        // 不存在的路径应当返回 Err，而不是崩溃。
        let r = probe_with(Some("/definitely/not/here/libonnxruntime.so"));
        if r.is_ok() {
            // 某些环境里系统真的装了 ORT，跳过断言。
            return;
        }
        let msg = r.unwrap_err();
        assert!(msg.contains("ONNX Runtime"));
    }

    #[test]
    fn accel_parse_and_candidates() {
        assert_eq!(Accel::parse(""), Accel::Auto);
        assert_eq!(Accel::parse("auto"), Accel::Auto);
        assert_eq!(Accel::parse("XNNPACK"), Accel::Xnnpack);
        assert_eq!(Accel::parse(" nnapi "), Accel::Nnapi);
        assert_eq!(Accel::parse("cpu"), Accel::Cpu);
        assert_eq!(Accel::parse("none"), Accel::Cpu);
        assert_eq!(Accel::parse("什么乱写的"), Accel::Auto);
        assert!(Accel::Auto.candidates().contains(&"XNNPACK"));
        assert!(Accel::Auto.candidates().contains(&"NNAPI"));
        assert!(Accel::Xnnpack.candidates().contains(&"XNNPACK"));
        assert!(Accel::Nnapi.candidates().is_empty() == false);
        assert!(Accel::Cpu.candidates().is_empty());
        // XNNPACK 带线程预算，NNAPI 开 fp16。
        assert_eq!(
            ep_options("XNNPACK", 4),
            vec![("intra_op_num_threads", "4".to_string())]
        );
        assert_eq!(ep_options("NNAPI", 2), vec![("use_fp16", "1".to_string())]);
        assert!(ep_options("未知", 2).is_empty());
    }
}
