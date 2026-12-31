function Test-WindowsReleaseVersion([string]$Version) {
  if ($Version -cnotmatch '\A(?:0|[1-9][0-9]{0,4})(?:\.(?:0|[1-9][0-9]{0,4})){2}(?:-beta\.[1-9][0-9]{0,8})?\+[1-9][0-9]{0,4}\z') { return $false }
  $name, $number = $Version.Split('+')
  foreach ($field in ($name.Split('-')[0].Split('.') + $number)) {
    if ([int]$field -gt 65535) { return $false }
  }
  return $true
}
