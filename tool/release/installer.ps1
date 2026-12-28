param(
  [Parameter(Mandatory)][string]$Package,
  [Parameter(Mandatory)][string]$Version,
  [string]$Compiler = "$([Environment]::GetFolderPath('ProgramFilesX86'))\Inno Setup 6\ISCC.exe",
  [switch]$Smoke
)
$ErrorActionPreference = 'Stop'
if ($Version -cnotmatch '\A\d+\.\d+\.\d+(-beta\.[1-9]\d*)?\+[1-9]\d*\z') {
  throw 'Invalid version'
}
$zip = Get-Item -LiteralPath $Package
$temp = [IO.Directory]::CreateTempSubdirectory('publisher-build-')
try {
  $current = Join-Path $temp.FullName current
  [IO.Compression.ZipFile]::ExtractToDirectory($zip.FullName, $current)
  $exe = Join-Path $current app_publisher.exe
  if ((Get-Item -LiteralPath $exe).VersionInfo.ProductVersion -cne $Version) { throw 'Version mismatch' }
  # App-local runtime for clean Windows accounts without a machine-wide VC++ install.
  $vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio\Installer\vswhere.exe'
  $crt = & $vswhere -latest -products '*' -find 'VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT\msvcp140.dll' |
    Sort-Object -Descending | Select-Object -First 1
  if (!$crt) { throw 'Visual C++ x64 runtime missing' }
  foreach ($name in 'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll') {
    $dll = Join-Path (Split-Path $crt) $name
    if ((Get-AuthenticodeSignature -LiteralPath $dll).Status -ne 'Valid') { throw 'Invalid VC++ runtime' }
    Copy-Item -LiteralPath $dll -Destination $current
  }
  [IO.File]::WriteAllText((Join-Path $current version.txt), $Version)
  $flags = @("/DVersion=$Version", "/DPayload=$($temp.FullName)", "/O$($zip.DirectoryName)")
  if ($Smoke) { $flags += '/DSmoke=1' }
  & $Compiler /Qp @flags "$PSScriptRoot\setup.iss"
  if ($LASTEXITCODE) { throw 'Inno Setup compilation failed' }
} finally {
  $temp.Delete($true)
}
