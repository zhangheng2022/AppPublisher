param(
  [Parameter(Mandatory)][string]$Package,
  [Parameter(Mandatory)][string]$Version
)

$ErrorActionPreference = 'Stop'
$fingerprint = 'DC52974F87D8DEE0B27566DE6A6BA800518A716743D0BA35A471B7B9F1730FE5'
$name = "AppPublisher-$Version-Windows-x64.zip"
$file = Get-Item -LiteralPath $Package
if ($file.Name -cne $name) { throw 'Unexpected package name' }

# Only the EXE crosses the signing boundary. Never run the build on this runner.
$temp = [IO.Directory]::CreateTempSubdirectory('app-publisher-')
$exe = Join-Path $temp.FullName 'app_publisher.exe'
try {
  $archive = [IO.Compression.ZipFile]::Open($file.FullName, 'Update')
  try {
    $entries = @($archive.Entries | Where-Object FullName -eq 'app_publisher.exe')
    if ($entries.Count -ne 1 -or $entries[0].FullName -cne 'app_publisher.exe') {
      throw 'Expected one app_publisher.exe'
    }
    [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0], $exe)
    if ((Get-Item $exe).VersionInfo.ProductVersion -cne $Version -or
        (Get-AuthenticodeSignature $exe).Status -ne 'NotSigned') {
      throw 'Unexpected EXE version or existing signature'
    }

    $pfx = [Convert]::FromBase64String($env:WINDOWS_PFX_BASE64)
    $cert = [Security.Cryptography.X509Certificates.X509Certificate2]::new(
      $pfx, $env:WINDOWS_PFX_PASSWORD,
      [Security.Cryptography.X509Certificates.X509KeyStorageFlags]::UserKeySet)
    try {
      $now = Get-Date
      if (!$cert.HasPrivateKey -or $cert.GetCertHashString('SHA256') -ne $fingerprint -or
          $now -lt $cert.NotBefore -or $now -ge $cert.NotAfter) {
        throw 'Wrong or expired code signing certificate'
      }
      Set-AuthenticodeSignature -LiteralPath $exe -Certificate $cert -HashAlgorithm SHA256 -IncludeChain Signer | Out-Null
    } finally {
      $cert.Dispose()
    }
    $entries[0].Delete()
    [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $exe, 'app_publisher.exe') | Out-Null
  } finally {
    $archive.Dispose()
  }

  $archive = [IO.Compression.ZipFile]::OpenRead($file.FullName)
  try {
    [IO.Compression.ZipFileExtensions]::ExtractToFile($archive.GetEntry('app_publisher.exe'), $exe, $true)
  } finally {
    $archive.Dispose()
  }
  $signature = Get-AuthenticodeSignature $exe
  # A self-signed chain is untrusted. Check the embedded signature without adding a trusted root.
  if ($signature.Status -notin 'Valid', 'NotTrusted', 'UnknownError' -or
      $signature.SignerCertificate.GetCertHashString('SHA256') -ne $fingerprint) {
    throw 'Invalid Authenticode signature'
  }
  $bytes = [IO.File]::ReadAllBytes($exe)
  $header = [BitConverter]::ToInt32($bytes, 60) + 24
  if ([BitConverter]::ToUInt16($bytes, $header) -ne 0x20b) { throw 'Expected PE32+' }
  $table = $header + 144
  $offset = [BitConverter]::ToUInt32($bytes, $table)
  if ($offset + [BitConverter]::ToUInt32($bytes, $table + 4) -ne $bytes.Length) { throw 'Bad certificate table' }
  $cms = [Security.Cryptography.Pkcs.SignedCms]::new()
  $cms.Decode([byte[]]$bytes[($offset + 8)..($bytes.Length - 1)])
  $cms.CheckSignature($true)
  # Authenticode skips the PE checksum, security directory entry and certificate table.
  $hash = [Security.Cryptography.IncrementalHash]::CreateHash('SHA256')
  try {
    $hash.AppendData($bytes, 0, ($header + 64))
    $hash.AppendData($bytes, ($header + 68), ($table - $header - 68))
    $hash.AppendData($bytes, ($table + 8), ($offset - $table - 8))
    $digest = [Convert]::ToHexString($hash.GetHashAndReset())
  } finally {
    $hash.Dispose()
  }
  if ($cms.SignerInfos.Count -ne 1 -or $cms.SignerInfos[0].Certificate.GetCertHashString('SHA256') -ne $fingerprint -or
      ![Convert]::ToHexString($cms.ContentInfo.Content).EndsWith("060960864801650304020105000420$digest")) {
    throw 'Signed PE digest or signer mismatch'
  }
  $sha = (Get-FileHash -LiteralPath $file.FullName).Hash.ToLowerInvariant()
  "$sha  $name" | Set-Content -LiteralPath "$($file.FullName).sha256" -Encoding ascii
  "sha256=$sha" >> $env:GITHUB_OUTPUT
  "certificate=$fingerprint" >> $env:GITHUB_OUTPUT
} finally {
  [IO.File]::Delete($exe)
  $temp.Delete()
}
