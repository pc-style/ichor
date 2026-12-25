# Writes `dxbc.blood` from `pkg/render/shaders.hlsl`. Run it on Windows after a change to the shaders. It needs `fxc.exe`,
# which comes with the Windows SDK.
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
$fxc = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\fxc.exe" | Sort-Object FullName | Select-Object -Last 1
$out = [System.Text.StringBuilder]::new()
[void]$out.Append("/// The shaders for Direct3D 11, compiled. ``dxbc.ps1`` writes this file from ``pkg/render/shaders.hlsl``, so do not edit it.`n")
[void]$out.Append("namespace ichor.direct3d`n")
$code = Join-Path ([System.IO.Path]::GetTempPath()) "ichor.dxbc"
foreach ($entry in "slot_vertex", "plain_vertex", "quad_vertex", "glyph_vertex", "direct_vertex",
    "plain_fragment", "shadow_fragment", "quad_fragment", "outline_fragment", "image_fragment", "glyph_fragment", "group_fragment") {
    $model = if ($entry.EndsWith("_vertex")) { "vs_5_0" } else { "ps_5_0" }
    & $fxc.FullName /nologo /T $model /E $entry /O3 /Qstrip_reflect /Qstrip_debug /Fo $code ../render/shaders.hlsl
    if ($LASTEXITCODE -ne 0) { throw "fxc refused $entry" }
    $bytes = [System.IO.File]::ReadAllBytes($code)
    $words = for ($i = 0; $i -lt $bytes.Length; $i += 4) { [BitConverter]::ToUInt32($bytes, $i) }
    [void]$out.Append("`npriv const $($entry.ToUpper()): [u32; $($words.Count)] = [`n")
    for ($i = 0; $i -lt $words.Count; $i += 20) {
        $last = [Math]::Min($i + 19, $words.Count - 1)
        [void]$out.Append("    " + ($words[$i..$last] -join ", ") + $(if ($last -lt $words.Count - 1) { "," } else { "" }) + "`n")
    }
    [void]$out.Append("]`n")
}
[System.IO.File]::WriteAllText((Join-Path $PSScriptRoot "dxbc.blood"), $out.ToString())
