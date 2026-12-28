import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

// Only constant local commands go to Windows PowerShell. Release data and paths
// are passed as bytes or environment values, never as script text.
const _pin = 'DC52974F87D8DEE0B27566DE6A6BA800518A716743D0BA35A471B7B9F1730FE5';
String get _shell => p.join(
  Platform.environment['SystemRoot']!,
  'System32',
  'WindowsPowerShell',
  'v1.0',
  'powershell.exe',
);

List<String> _args(String command) => [
  '-NoLogo',
  '-NoProfile',
  '-NonInteractive',
  '-WindowStyle',
  'Hidden',
  '-Command',
  "$_common\n$command",
];

const _common = r'''
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$PSHOME\Modules"
Add-Type -AssemblyName System.Security
function Confirm-Certificate($cert) {
  $hash = [Security.Cryptography.SHA256]::Create().ComputeHash($cert.RawData)
  if ([BitConverter]::ToString($hash).Replace('-','') -cne $env:AP_PIN -or
      (Get-Date) -lt $cert.NotBefore -or (Get-Date) -ge $cert.NotAfter) {
    throw 'Unrecognized publisher'
  }
}
''';

Future<String> _verify(File file, String command, [String? digest]) async {
  final result = await Process.run(
    _shell,
    _args(command),
    environment: {
      'AP_PIN': _pin,
      'AP_FILE': file.absolute.path,
      'AP_SHA': ?digest,
    },
  ).timeout(const Duration(seconds: 45));
  if (result.exitCode != 0) throw const FormatException('签名校验失败');
  return (result.stdout as String).trim();
}

Future<String> verifyManifest(File file) async {
  final result = await _verify(file, r'''
$cms = New-Object Security.Cryptography.Pkcs.SignedCms
$cms.Decode([IO.File]::ReadAllBytes($env:AP_FILE))
if ($cms.SignerInfos.Count -ne 1) { throw 'Invalid manifest' }
$cms.CheckSignature($true)
Confirm-Certificate $cms.SignerInfos[0].Certificate
[Convert]::ToBase64String($cms.ContentInfo.Content)
''');
  return utf8.decode(base64Decode(result));
}

// The SHA-256 in the verified CMS covers every byte, including the PE
// certificate table. Keep the file locked against replacement through launch.
const _verifySetup = r'''
$lock = [IO.File]::Open($env:AP_FILE,'Open','Read','Read')
$digest = [Security.Cryptography.SHA256]::Create().ComputeHash($lock)
if ([BitConverter]::ToString($digest).Replace('-','') -ne $env:AP_SHA) { throw 'Digest mismatch' }
$signature = Get-AuthenticodeSignature -LiteralPath $env:AP_FILE
if ($signature.Status -notin 'Valid','NotTrusted','UnknownError') { throw 'Bad installer signature' }
Confirm-Certificate $signature.SignerCertificate
''';

Future<void> checkInstaller(File file, String digest) async {
  await _verify(file, _verifySetup, digest);
}

Future<bool> installUpdate(
  File setup,
  String digest,
  String version,
  bool Function() canExit,
) async {
  final ready = File(
    p.join(
      setup.parent.path,
      'ready-$pid-${DateTime.now().microsecondsSinceEpoch}',
    ),
  );
  final helper = await Process.start(
    _shell,
    _args(_verifySetup + _install),
    workingDirectory: setup.parent.path,
    environment: {
      'AP_PIN': _pin,
      'AP_FILE': setup.absolute.path,
      'AP_SHA': digest,
      'AP_PID': '$pid',
      'AP_VERSION': version,
      'AP_READY': ready.path,
    },
  );
  await helper.stdin.close();
  var ended = false;
  unawaited(
    helper.exitCode.then((_) {
      ended = true;
    }),
  );
  unawaited(helper.stderr.drain<void>());
  unawaited(helper.stdout.drain<void>());
  for (var i = 0; i < 300 && !ended; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (ready.existsSync()) {
      if (!canExit()) {
        ready.writeAsStringSync('cancel');
        return false;
      }
      ready.deleteSync();
      return true;
    }
  }
  throw const ProcessException('Setup', [], '无法启动安装程序');
}

const _install = r'''
$old = Get-Process -Id $env:AP_PID
$updates = Split-Path -Parent $env:AP_FILE
$root = Split-Path -Parent $updates
$current = Join-Path $root 'current'
$exe = Join-Path $current 'app_publisher.exe'
$backup = Join-Path $updates 'previous'
$failed = Join-Path $updates 'failed'
if ($old.Path -ne $exe -or (Test-Path -LiteralPath $backup)) { throw 'Check installation' }
[IO.File]::WriteAllText($env:AP_READY,'ready')
for($n=0; $n -lt 450; $n++) {
  if ($old.WaitForExit(100)) { break }
  if ((Test-Path -LiteralPath $env:AP_READY) -and
      [IO.File]::ReadAllText($env:AP_READY) -eq 'cancel') {
    [IO.File]::Delete($env:AP_READY)
    exit 1
  }
}
if (!$old.HasExited -or (Test-Path -LiteralPath $env:AP_READY)) { exit 1 }
try {
  $copy = Join-Path $updates 'copying'
  if (Test-Path -LiteralPath $copy) { throw 'Check interrupted backup' }
  Copy-Item -LiteralPath $current -Destination $copy -Recurse
  [IO.Directory]::Move($copy,$backup)
  $job = Start-Process -FilePath $env:AP_FILE -ArgumentList @('/VERYSILENT','/NORESTART','/SUPPRESSMSGBOXES','/SP-',('/DIR="' + $root + '"')) -PassThru -Wait -WindowStyle Hidden
  if ($job.ExitCode -ne 0 -or (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion -cne $env:AP_VERSION) { throw 'Installation failed' }
  $probe = Start-Process -FilePath $exe -WorkingDirectory $current -ArgumentList '--verify-update' -WindowStyle Hidden -PassThru
  if (!$probe.WaitForExit(30000)) {
    # The isolated probe never opens the user library.
    $probe.Kill()
    $probe.WaitForExit()
    throw 'Startup timed out'
  }
  if ($probe.ExitCode -ne 42) { throw 'Startup failed' }
  [IO.Directory]::Move($backup,(Join-Path $updates 'verified-old'))
} catch {
  [IO.File]::WriteAllText($failed,'repair')
  if (Test-Path -LiteralPath $backup) {
    if (Test-Path -LiteralPath $current) {
      [IO.Directory]::Move($current,(Join-Path $updates ([guid]::NewGuid().ToString())))
    }
    [IO.Directory]::Move($backup,$current)
  }
} finally {
  $lock.Dispose()
}
# Do not pass updater parameters to the restarted app.
foreach ($name in 'AP_FILE','AP_SHA','AP_PIN','AP_PID','AP_VERSION','AP_READY') {
  [Environment]::SetEnvironmentVariable($name,$null)
}
Set-Location -LiteralPath $current
[void][Diagnostics.Process]::Start($exe)
''';
