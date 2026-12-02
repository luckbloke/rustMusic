#requires -Version 5.1
<#
.SYNOPSIS
    构建声澜音乐 Android APK：先交叉编译 Rust 核心，再交给 Flutter 打包。

.EXAMPLE
    $env:ANDROID_HOME = "C:\Android\Sdk"
    .\scripts\build_android.ps1

.EXAMPLE
    .\scripts\build_android.ps1 -Abi arm64-v8a -SkipFlutter

.EXAMPLE
    # 完整版：把 170 MB 的离线歌声模型一起打进 APK（首次启动可在设置页释放）
    .\scripts\build_android.ps1 -TtsModel bundled
#>
param(
    [ValidateSet('all', 'arm64-v8a')]
    [string]$Abi = 'arm64-v8a',

    [switch]$SkipFlutter,

    # lite = 不含模型（首次使用时在设置页下载）；bundled = 打进 APK
    [ValidateSet('lite', 'bundled')]
    [string]$TtsModel = 'lite',

    # bundled 时的模型来源目录（需含 model.onnx 与 tokens.txt）
    [string]$TtsModelSource = '',

    # 构建后保留 app/assets/tts_model（默认构建完就删，避免仓库里躺 170 MB）
    [switch]$KeepTtsAssets,

    [string]$SdkRoot = ''
)

$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$NativeDir = Join-Path $Root 'native'
$AppDir = Join-Path $Root 'app'
$JniRoot = Join-Path $AppDir 'android\app\src\main\jniLibs'
$NdkVersion = '28.2.13676358'

if (-not $SdkRoot) {
    $SdkRoot = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT }
}
if (-not $SdkRoot) {
    throw '请设置 ANDROID_HOME 或通过 -SdkRoot 指定 Android SDK 路径。'
}

$Ndk = if ($env:ANDROID_NDK_HOME) {
    $env:ANDROID_NDK_HOME
} else {
    Join-Path $SdkRoot "ndk\$NdkVersion"
}
if (-not (Test-Path $Ndk)) {
    throw "找不到 NDK：$Ndk。请安装 NDK $NdkVersion，或设置 ANDROID_NDK_HOME。"
}

$ClangBin = Join-Path $Ndk 'toolchains\llvm\prebuilt\windows-x86_64\bin'
if (-not (Test-Path (Join-Path $ClangBin 'clang.exe'))) {
    throw "找不到 NDK clang：$ClangBin"
}

$Targets = @(
    [pscustomobject]@{ Abi = 'arm64-v8a';   Rust = 'aarch64-linux-android';      Clang = 'aarch64-linux-android24' }
)

# ONNX Runtime 1.22.0 只放入 arm64-v8a；旧 ABI 目录会让 Flutter 打出缺 ORT 的包。
foreach ($stale in @('armeabi-v7a', 'x86_64', 'x86')) {
    $dir = Join-Path $JniRoot $stale
    if (Test-Path $dir) {
        Write-Host "==> 移除旧 ABI 目录: $dir"
        Remove-Item $dir -Recurse -Force
    }
}

if ($Abi -ne 'all') {
    $Targets = $Targets | Where-Object { $_.Abi -eq $Abi }
}

Write-Host "==> 项目根目录: $Root"
Write-Host "==> NDK: $Ndk"
Write-Host "==> 目标 ABI: $($Targets.Abi -join ', ')"

Push-Location $NativeDir
try {
    foreach ($Target in $Targets) {
        Write-Host ""
        Write-Host "==> 编译 Rust: $($Target.Rust) -> $($Target.Abi)"

        $envName = 'CARGO_TARGET_' + ($Target.Rust -replace '-', '_').ToUpperInvariant() + '_LINKER'
        Set-Item -Path "Env:$envName" -Value (Join-Path $ClangBin 'clang.exe')
        $env:RUSTFLAGS = "-C link-arg=--target=$($Target.Clang) -C link-arg=-Wl,-z,max-page-size=16384"

        & cargo build --release --target $Target.Rust
        if ($LASTEXITCODE -ne 0) {
            throw "Rust 编译失败：$($Target.Rust)"
        }

        $Built = Join-Path $NativeDir "target\$($Target.Rust)\release\libmelody_native.so"
        if (-not (Test-Path $Built)) {
            throw "未找到编译产物：$Built"
        }
        $DestDir = Join-Path $JniRoot $Target.Abi
        New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
        Copy-Item $Built (Join-Path $DestDir 'libmelody_native.so') -Force
        Write-Host "    已复制 -> $DestDir\libmelody_native.so"
    }
} finally {
    Pop-Location
    Remove-Item Env:RUSTFLAGS -ErrorAction SilentlyContinue
}

if ($SkipFlutter) {
    Write-Host ""
    Write-Host '==> 已跳过 Flutter 打包（-SkipFlutter）。'
    exit 0
}

# ---- 离线歌声模型：lite（默认，不含模型）/ bundled（打进 APK） --------------
$Pubspec = Join-Path $AppDir 'pubspec.yaml'
$TtsAssetsDir = Join-Path $AppDir 'assets\tts_model'
$CopiedTts = $false

function Set-TtsAssets([string]$Mode) {
    $text = [IO.File]::ReadAllText($Pubspec)
    $block = if ($Mode -eq 'bundled') {
        "    - assets/tts_model/model.onnx`r`n    - assets/tts_model/tokens.txt`r`n"
    } else { '' }
    # 末尾标记要连缩进一起捕获，否则 lite 还原后注释会顶到行首。
    $pattern = '(?s)([ \t]*# BEGIN tts-assets[^\n]*\r?\n).*?([ \t]*# END tts-assets)'
    if (-not [regex]::IsMatch($text, $pattern)) {
        throw 'pubspec.yaml 里找不到 tts-assets 标记块'
    }
    $updated = [regex]::Replace($text, $pattern, ('$1' + $block + '$2'))
    [IO.File]::WriteAllText($Pubspec, $updated, (New-Object System.Text.UTF8Encoding($false)))
}

if ($TtsModel -eq 'bundled') {
    $src = if ($TtsModelSource) { $TtsModelSource } else { 'D:\rustreader\rustreader\app\assets\tts_model' }
    if (-not (Test-Path (Join-Path $src 'model.onnx'))) {
        throw "找不到离线歌声模型：$src\model.onnx。可用 -TtsModelSource 指定目录。"
    }
    New-Item -ItemType Directory -Force -Path $TtsAssetsDir | Out-Null
    Copy-Item (Join-Path $src 'model.onnx') $TtsAssetsDir -Force
    Copy-Item (Join-Path $src 'tokens.txt') $TtsAssetsDir -Force
    Set-TtsAssets 'bundled'
    $CopiedTts = $true
    $mb = [math]::Round((Get-Item (Join-Path $TtsAssetsDir 'model.onnx')).Length / 1MB, 1)
    Write-Host "==> 已加入离线歌声模型（$mb MB），APK 体积将增加约 $mb MB" -ForegroundColor Yellow
} else {
    Set-TtsAssets 'lite'
    Write-Host '==> 轻量包：不含离线歌声模型（设置页可下载）'
}

Push-Location $AppDir
try {
    $Flutter = 'flutter'
    if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
        $candidate = 'D:\sdk\flutter\flutter\bin\flutter.bat'
        if (Test-Path $candidate) {
            $Flutter = $candidate
        } else {
            throw '找不到 flutter 命令，请把 Flutter 加入 PATH 或修改脚本里的候选路径。'
        }
    }

    Write-Host ""
    Write-Host '==> flutter pub get'
    & $Flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'flutter pub get 失败' }

    Write-Host ""
    Write-Host '==> flutter build apk --release --target-platform android-arm64'
    & $Flutter build apk --release --target-platform android-arm64
    if ($LASTEXITCODE -ne 0) { throw 'flutter build apk 失败' }
} finally {
    Pop-Location
    # 还原成轻量配置，避免下次误把 170 MB 打进包里。
    Set-TtsAssets 'lite'
    if ($CopiedTts -and -not $KeepTtsAssets) {
        Remove-Item $TtsAssetsDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$Apk = Join-Path $AppDir 'build\app\outputs\flutter-apk\app-release.apk'
if (Test-Path $Apk) {
    $Size = [math]::Round((Get-Item $Apk).Length / 1MB, 2)
    Write-Host ""
    Write-Host "==> 构建完成：$Apk ($Size MB)"
    Write-Host "    安装：adb install -r `"$Apk`""
} else {
    throw '构建结束，但未找到 app-release.apk。'
}
