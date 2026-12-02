<#
  生成“声澜音乐”启动图标。
  - 传统图标 PNG：res/mipmap-*/ic_launcher.png（API 24/25）
  - 自适应图标前景：res/mipmap-*/ic_launcher_foreground.png（API 26+）
  - 商店素材：docs/icon-1024.png
  运行：powershell -NoProfile -ExecutionPolicy Bypass -File scripts\make_icon.ps1
#>

Add-Type -AssemblyName System.Drawing

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$resRoot = Join-Path $root 'app\android\app\src\main\res'
$docsDir = Join-Path $root 'docs'
New-Item -ItemType Directory -Force -Path $docsDir | Out-Null

$code = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

public static class IconKit
{
    static GraphicsPath RoundedRect(RectangleF r, float radius)
    {
        var p = new GraphicsPath();
        float d = radius * 2f;
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    static GraphicsPath SineWave(float s, float amp, float freq, float phase, float x0, float x1, float scale)
    {
        var pts = new List<PointF>();
        const int steps = 180;
        for (int i = 0; i <= steps; i++)
        {
            float t = (float)i / steps;
            float x = x0 + (x1 - x0) * t;
            float env = (float)Math.Sin(Math.PI * t);
            float y = s * 0.5f - s * amp * env * (float)Math.Sin(2 * Math.PI * freq * t + phase);
            x = s * 0.5f + (x - s * 0.5f) * scale;
            y = s * 0.5f + (y - s * 0.5f) * scale;
            pts.Add(new PointF(x, y));
        }
        var p = new GraphicsPath();
        p.AddCurve(pts.ToArray(), 0.5f);
        return p;
    }

    static void DrawWaves(Graphics g, float s, float scale, float glowBoost)
    {
        float[] amp   = { 0.135f, 0.165f, 0.115f };
        float[] freq  = { 1.15f, 0.95f, 1.40f };
        float[] phase = { 0.0f, (float)Math.PI * 0.5f, (float)Math.PI };
        Color[] core = {
            Color.FromArgb(255, 120, 236, 252),
            Color.FromArgb(255, 178, 152, 255),
            Color.FromArgb(255, 250, 132, 196)
        };
        Color[] glow = {
            Color.FromArgb(Math.Min(255, (int)(90 * glowBoost)), 86, 210, 255),
            Color.FromArgb(Math.Min(255, (int)(80 * glowBoost)), 150, 120, 255),
            Color.FromArgb(Math.Min(255, (int)(80 * glowBoost)), 240, 110, 190)
        };

        for (int i = 0; i < amp.Length; i++)
        {
            using (var path = SineWave(s, amp[i], freq[i], phase[i], s * 0.145f, s * 0.855f, scale))
            {
                using (var pen = new Pen(glow[i], s * 0.085f * scale))
                {
                    pen.StartCap = LineCap.Round;
                    pen.EndCap = LineCap.Round;
                    pen.LineJoin = LineJoin.Round;
                    g.DrawPath(pen, path);
                }
                using (var pen = new Pen(core[i], s * 0.046f * scale))
                {
                    pen.StartCap = LineCap.Round;
                    pen.EndCap = LineCap.Round;
                    pen.LineJoin = LineJoin.Round;
                    g.DrawPath(pen, path);
                }
            }
        }
    }

    static void DrawNoise(Graphics g, GraphicsPath clip)
    {
        using (var noise = new Bitmap(128, 128, PixelFormat.Format32bppArgb))
        {
            var rnd = new Random(20261130);
            for (int y = 0; y < 128; y++)
            {
                for (int x = 0; x < 128; x++)
                {
                    int a = rnd.Next(0, 8);
                    bool light = rnd.Next(2) == 0;
                    noise.SetPixel(x, y, light ? Color.FromArgb(a, 255, 255, 255) : Color.FromArgb(a, 0, 0, 0));
                }
            }
            var state = g.Save();
            g.SetClip(clip);
            using (var brush = new TextureBrush(noise, WrapMode.Tile))
            {
                g.FillPath(brush, clip);
            }
            g.Restore(state);
        }
    }

    public static void RenderIcon(int size, string path)
    {
        float s = size;
        using (var bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb))
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.CompositingQuality = CompositingQuality.HighQuality;
            g.Clear(Color.Transparent);

            var rect = new RectangleF(s * 0.02f, s * 0.02f, s * 0.96f, s * 0.96f);
            using (var bg = RoundedRect(rect, s * 0.235f))
            {
                using (var brush = new LinearGradientBrush(rect, Color.FromArgb(255, 9, 7, 26), Color.FromArgb(255, 8, 22, 54), 60f, true))
                {
                    var blend = new ColorBlend(3);
                    blend.Colors = new Color[] {
                        Color.FromArgb(255, 10, 8, 28),
                        Color.FromArgb(255, 48, 23, 98),
                        Color.FromArgb(255, 8, 22, 56)
                    };
                    blend.Positions = new float[] { 0f, 0.58f, 1f };
                    brush.InterpolationColors = blend;
                    g.FillPath(brush, bg);
                }

                // 中央衬托光晕
                var haloC = new RectangleF(s * 0.10f, s * 0.20f, s * 0.80f, s * 0.58f);
                using (var haloP = new GraphicsPath())
                {
                    haloP.AddEllipse(haloC);
                    using (var halo = new PathGradientBrush(haloP))
                    {
                        halo.CenterColor = Color.FromArgb(52, 128, 92, 255);
                        halo.SurroundColors = new Color[] { Color.FromArgb(0, 128, 92, 255) };
                        g.FillPath(halo, haloP);
                    }
                }

                if (s >= 512) DrawNoise(g, bg);

                // 四角暗角
                using (var vigP = new GraphicsPath())
                {
                    vigP.AddEllipse(new RectangleF(s * -0.15f, s * -0.12f, s * 1.30f, s * 1.30f));
                    using (var vig = new PathGradientBrush(vigP))
                    {
                        vig.CenterColor = Color.FromArgb(0, 0, 0, 0);
                        vig.SurroundColors = new Color[] { Color.FromArgb(72, 3, 2, 12) };
                        g.FillPath(vig, vigP);
                    }
                }

                var state = g.Save();
                g.SetClip(bg);
                DrawWaves(g, s, 1.0f, 1.0f);
                g.Restore(state);
            }

            bmp.Save(path, ImageFormat.Png);
        }
    }

    public static void RenderLogo(int size, string path)
    {
        float s = size;
        using (var bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb))
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.CompositingQuality = CompositingQuality.HighQuality;
            g.Clear(Color.Transparent);
            DrawWaves(g, s, 1.0f, 1.3f);
            bmp.Save(path, ImageFormat.Png);
        }
    }

    public static void RenderForeground(int size, string path)
    {
        float s = size;
        using (var bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb))
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.CompositingQuality = CompositingQuality.HighQuality;
            g.Clear(Color.Transparent);
            DrawWaves(g, s, 0.78f, 1.15f);
            bmp.Save(path, ImageFormat.Png);
        }
    }
}
'@

$refs = @(
  [System.Drawing.Bitmap].Assembly.Location,
  [System.Drawing.Color].Assembly.Location
) | Select-Object -Unique

Add-Type -TypeDefinition $code -ReferencedAssemblies $refs

# 传统图标
$legacy = @(
  @{ Dir = 'mipmap-mdpi';    Size = 48 },
  @{ Dir = 'mipmap-hdpi';    Size = 72 },
  @{ Dir = 'mipmap-xhdpi';   Size = 96 },
  @{ Dir = 'mipmap-xxhdpi';  Size = 144 },
  @{ Dir = 'mipmap-xxxhdpi'; Size = 192 }
)

# 自适应图标前景（108dp）
$foreground = @(
  @{ Dir = 'mipmap-mdpi';    Size = 108 },
  @{ Dir = 'mipmap-hdpi';    Size = 162 },
  @{ Dir = 'mipmap-xhdpi';   Size = 216 },
  @{ Dir = 'mipmap-xxhdpi';  Size = 324 },
  @{ Dir = 'mipmap-xxxhdpi'; Size = 432 }
)

foreach ($t in $legacy) {
  $dir = Join-Path $resRoot $t.Dir
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $path = Join-Path $dir 'ic_launcher.png'
  [IconKit]::RenderIcon($t.Size, $path)
  Write-Host ("icon        -> {0} ({1}px)" -f $path, $t.Size)
}

foreach ($t in $foreground) {
  $dir = Join-Path $resRoot $t.Dir
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $path = Join-Path $dir 'ic_launcher_foreground.png'
  [IconKit]::RenderForeground($t.Size, $path)
  Write-Host ("foreground  -> {0} ({1}px)" -f $path, $t.Size)
}

$logoPath = Join-Path $resRoot 'drawable-nodpi\splash_logo.png'
New-Item -ItemType Directory -Force -Path (Split-Path $logoPath) | Out-Null
[IconKit]::RenderLogo(512, $logoPath)
Write-Host "splash logo -> $logoPath (512px)"

$master = Join-Path $docsDir 'icon-1024.png'
[IconKit]::RenderIcon(1024, $master)
Write-Host "master      -> $master (1024px)"
