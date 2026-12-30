# Run with pwsh after windows.py. Do not use a production signing key here.
param(
  [Parameter(Mandatory)][string]$Package,
  [Parameter(Mandatory)][string]$Compiler
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$zip = Get-Item -LiteralPath $Package
if ($zip.Name -cnotmatch '^AppPublisher-(.+)-Windows-x64\.zip$') { throw 'Expected candidate ZIP' }
$version = $Matches[1]
$root = [IO.Directory]::CreateTempSubdirectory('AppPublisher test ').FullName
$rsa = [Security.Cryptography.RSA]::Create(2048)
try {
  $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new(
    'CN=AppPublisher isolated test', $rsa, 'SHA256', [Security.Cryptography.RSASignaturePadding]::Pkcs1)
  $oids = [Security.Cryptography.OidCollection]::new()
  $null = $oids.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.3'))
  $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($oids, $false))
  $cert = $request.CreateSelfSigned([DateTimeOffset]::Now.AddMinutes(-5), [DateTimeOffset]::Now.AddDays(1))
  $pin = $cert.GetCertHashString('SHA256')
  $env:WINDOWS_PFX_PASSWORD = [guid]::NewGuid().ToString()
  $env:WINDOWS_PFX_BASE64 = [Convert]::ToBase64String($cert.Export('Pfx',$env:WINDOWS_PFX_PASSWORD))
  $env:GITHUB_OUTPUT = Join-Path $root 'output.txt'
  $env:RELEASE_NOTES = '测试安装包'
  $copy = Join-Path $root $zip.Name
  Copy-Item -LiteralPath $zip.FullName -Destination $copy
  $sign = Join-Path $root sign.ps1
  $script = Get-Content tool/release/sign_windows.ps1 -Raw
  $production = [regex]::Match($script,"[A-F0-9]{64}").Value
  if (!$production) { throw 'Missing signer pin' }
  $script.Replace($production, $pin) | Set-Content $sign
  & $sign -Package $copy -Version $version
  & ./tool/release/installer.ps1 -Package $copy -Version $version -Compiler $Compiler -Smoke
  & $sign -Package (Join-Path $root "AppPublisher-$version-Windows-x64-Setup.exe") -Version $version
  $env:WINDOWS_PFX_BASE64 = $null
  $env:WINDOWS_PFX_PASSWORD = $null
  $env:APP_PUBLISHER_OFFLINE = '1'
  $env:LOCALAPPDATA = Join-Path $root profile
  $env:AP_TEST = $root
  $setup = Join-Path $root 'AppPublisher-Setup.exe'
  $dest = Join-Path $root install
  $argsForSetup = '/VERYSILENT /SP- /NORESTART /SUPPRESSMSGBOXES /DIR="' + $dest + '"'
  $result = Start-Process -FilePath $setup -ArgumentList $argsForSetup -WindowStyle Hidden -Wait -PassThru
  if ($result.ExitCode -ne 0) { throw 'Installation failed' }
  $exe = Join-Path $dest 'current\app_publisher.exe'
  if ((Get-Item $exe).VersionInfo.ProductVersion -cne $version) { throw 'Wrong app version' }
  $probe = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ArgumentList '--verify-update' -WindowStyle Hidden -PassThru
  if (!$probe.WaitForExit(30000) -or $probe.ExitCode -ne 42) { throw 'Startup probe failed' }
  $source = Get-Content lib/data/services/updates/windows_update.dart -Raw
  if (!$source.Contains($production)) { throw 'App and signing certificate pins differ' }
  # Keep the production relaunch path. Only the isolated test certificate differs.
  $source.Replace($production, $pin) | Set-Content (Join-Path $root windows_update.dart)
  @'
import 'dart:io';
import 'dart:convert';
import 'windows_update.dart';
Future<void> main() async {
  final root = Platform.environment['AP_TEST']!;
  final updates = Directory('$root/install/updates');
  if (File('${updates.path}/failed').existsSync()) {
    // The restored old version must not start another upgrade.
    File('${updates.path}/restart').writeAsStringSync(Platform.resolvedExecutable);
    return;
  }
  final file = File('$root/windows-x64.p7m');
  final payload = jsonDecode(await verifyManifest(file));
  final setup = File('$root/AppPublisher-Setup.exe');
  await checkInstaller(setup, payload['sha256']);
  final staged = await setup.copy('$root/install/updates/AppPublisher-Setup.exe');
  if (Platform.environment['TEST_ROLLBACK']=='1') {
    await installUpdate(staged, payload['sha256'], 'wrong-version', ()=>true);
    exit(0);
  }
  final bytes = file.readAsBytesSync();
  bytes[bytes.length-1] ^= 1;
  file.writeAsBytesSync(bytes);
  try { await verifyManifest(file); throw StateError('Accepted bad signature'); }
  on FormatException { }
  setup.writeAsBytesSync([1],mode: FileMode.append);
  try { await checkInstaller(setup, payload['sha256']); throw StateError('Accepted modified file'); }
  on FormatException { }
  final ready = await installUpdate(staged, payload['sha256'], payload['version'], ()=>true);
  if (!ready) throw StateError('No installation handoff');
  exit(0);
}
'@ | Set-Content (Join-Path $root check.dart)
  $updates = Join-Path $dest updates
  $null = New-Item -ItemType Directory $updates
  & dart compile exe "--packages=$PWD\.dart_tool\package_config.json" (Join-Path $root check.dart) -o $exe
  $restart = Join-Path $updates restart
  $oldHash = (Get-FileHash -LiteralPath $exe).Hash
  foreach ($case in '1','0') {
    $env:TEST_ROLLBACK = $case
    & $exe
    if ($case -eq '1') {
      for ($i=0; $i -lt 300 -and !(Test-Path $restart); $i++) { Start-Sleep -Milliseconds 200 }
      $failed = Join-Path $updates failed
      if (!(Test-Path $failed) -or !(Test-Path $restart) -or (Get-Content $restart) -ne $exe -or
          (Get-FileHash -LiteralPath $exe).Hash -ne $oldHash) { throw 'Rollback failed' }
      Remove-Item -LiteralPath $failed,$restart
    }
  }
  $library = Join-Path $env:LOCALAPPDATA 'AppPublisher\packages\library.sqlite'
  $app = $null
  try {
    for ($i=0; $i -lt 300; $i++) {
      Start-Sleep -Milliseconds 200
      $app = Get-Process -Name app_publisher -ErrorAction SilentlyContinue |
        Where-Object Path -eq $exe | Select-Object -First 1
      if ($app -and $app.MainWindowHandle -ne [IntPtr]::Zero -and $app.MainWindowTitle -eq 'AppPublisher' -and
          (Test-Path -LiteralPath $library)) { break }
    }
    if ($i -eq 300 -or !(Test-Path (Join-Path $updates verified-old)) -or (Test-Path (Join-Path $updates failed)) -or
        (Get-Item $exe).VersionInfo.ProductVersion -cne $version) { throw 'Upgrade or visible relaunch failed' }
    Write-Output "Passed installer, startup, signing, tamper, rollback, upgrade and visible relaunch checks for $version"
  } finally {
    if ($app -and !$app.HasExited) {
      if (!$app.CloseMainWindow() -or !$app.WaitForExit(10000)) { $app.Kill(); $app.WaitForExit() }
    }
  }
} finally {
  $rsa.Dispose()
  if ($cert) { $cert.Dispose() }
  $env:WINDOWS_PFX_BASE64 = $null
  $env:WINDOWS_PFX_PASSWORD = $null
  if ((Split-Path $root -Parent) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
      (Split-Path $root -Leaf) -like 'AppPublisher test *') {
    Remove-Item -LiteralPath $root -Recurse -Force
  }
}
