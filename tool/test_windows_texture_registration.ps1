# Run from an x64 MSVC Developer PowerShell, after building OpenPlayX for
# Windows with the real media_kit/libmpv dependencies.
param(
  [Parameter(Mandatory = $true)][string]$BuildDir,
  [Parameter(Mandatory = $true)][string]$FlutterEphemeral,
  [string]$SourceDir = "$PSScriptRoot\..\..\package-media-kit-video\windows",
  [string]$RuntimeDir,
  [string]$OutputDir = (Join-Path $env:TEMP "openplayx-texture-test-$PID")
)

$ErrorActionPreference = 'Stop'
$BuildDir = (Resolve-Path $BuildDir).Path
$FlutterEphemeral = (Resolve-Path $FlutterEphemeral).Path
$SourceDir = (Resolve-Path $SourceDir).Path
if (!$RuntimeDir) { $RuntimeDir = Join-Path $BuildDir 'runner\Release' }
$RuntimeDir = (Resolve-Path $RuntimeDir).Path
$compiler = (Get-Command cl.exe -ErrorAction Stop).Source
$null = New-Item -ItemType Directory -Force -Path $OutputDir

Push-Location $OutputDir
try {
  $exe = Join-Path (Get-Location).Path 'windows_texture_registration_test.exe'
  & $compiler /nologo /std:c++17 /EHsc /MD /DNOMINMAX /DUNICODE /D_UNICODE /DFLUTTER_DESKTOP_LIBRARY `
    /D_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR /DMEDIA_KIT_VIDEO_TEXTURE_REGISTRATION_TEST `
    "/I$SourceDir" "/I$FlutterEphemeral" "/I$FlutterEphemeral\cpp_client_wrapper\include" `
    "/I$BuildDir\ANGLE\include" "/I$BuildDir\libmpv\include" "/Fe$exe" `
    "$PSScriptRoot\windows_texture_registration_test.cc" "$SourceDir\video_output.cc" `
    "$SourceDir\angle_surface_manager.cc" "$SourceDir\utils.cc" /link `
    "$BuildDir\ANGLE\lib\libEGL.dll.lib" "$BuildDir\ANGLE\lib\libGLESv2.dll.lib" `
    "$BuildDir\libmpv\libmpv.dll.a" user32.lib
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

  $env:PATH = "$RuntimeDir;$BuildDir\ANGLE;$BuildDir\libmpv;$env:PATH"
  & $exe
  exit $LASTEXITCODE
} finally {
  Pop-Location
}
