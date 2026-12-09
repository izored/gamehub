# Epic Games launcher records (dot-sourced by scan-games.ps1, fetch-covers.ps1 and server.ps1). Read-only:
# Game Hub never writes Epic's files.
#
# Two generations of the launcher keep them in different places:
#  - The new Epic Games Launcher (0.131 and later, December 2026) lives in %LOCALAPPDATA%\com.epicgames.eglv2.
#    installations.jsonl is a log: a header line, then one JSON line per change to an install, so the last
#    line of an installationId wins. Its records carry no display name; the catalog cache below has it.
#    cache\prod\catalog-cache.json is its catalog cache (titles, key-art URLs).
#  - The old launcher kept one .item file per install in %ProgramData%\Epic\EpicGamesLauncher\Data\Manifests
#    and a base64 catalog cache in Data\Catalog\catcache.bin. The new launcher removes that folder when it
#    takes over, so both are read and the new launcher's records win.
# Neither reads anything inside a game's folder, so excluded drives are never touched here.

function Get-EpicNewRoot { return (Join-Path $env:LOCALAPPDATA 'com.epicgames.eglv2') }

# catalog items by "<namespace>/<itemId>": title, keyImages (type + url), mainGameItem (set on add-ons)
function Get-EpicCatalog {
  $map = @{}
  $old = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Catalog\catcache.bin'
  if (Test-Path -LiteralPath $old) {
    try {
      $items = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([IO.File]::ReadAllText($old))) | ConvertFrom-Json
      foreach ($it in $items) { if ($it.namespace -and $it.id) { $map["$($it.namespace)/$($it.id)"] = $it } }
    } catch { }
  }
  $new = Join-Path (Get-EpicNewRoot) 'cache\prod\catalog-cache.json'
  if (Test-Path -LiteralPath $new) {
    try {
      $j = [IO.File]::ReadAllText($new) | ConvertFrom-Json
      if ($j.items) { foreach ($p in $j.items.PSObject.Properties) { $it = $p.Value.item; if ($it -and $it.namespace -and $it.id) { $map["$($it.namespace)/$($it.id)"] = $it } } }
    } catch { }
  }
  return $map
}

# every install either launcher knows, as { name; dir; ns; item; app; exe; complete; addon }.
# exe is relative to dir. complete is false while a download or an update is still running.
function Get-EpicInstalls($Catalog = $null) {
  if ($null -eq $Catalog) { $Catalog = Get-EpicCatalog }
  $out = New-Object System.Collections.ArrayList
  $jl = Join-Path (Get-EpicNewRoot) 'installations.jsonl'
  if (Test-Path -LiteralPath $jl) {
    $last = [ordered]@{}
    foreach ($line in [IO.File]::ReadAllLines($jl)) {
      if (-not $line.Trim()) { continue }
      try { $j = $line | ConvertFrom-Json } catch { continue }
      if ($j.installationId) { $last[[string]$j.installationId] = $j }   # the header line has none
    }
    foreach ($j in $last.Values) {
      if (-not $j.dir -or $j.removed -or $j.deleted) { continue }
      $it = $Catalog["$($j.namespace)/$($j.itemId)"]
      [void]$out.Add([pscustomobject]@{
        name = $(if ($it) { [string]$it.title } else { '' }); dir = ([string]$j.dir).Replace('/', '\').TrimEnd('\')
        ns = [string]$j.namespace; item = [string]$j.itemId; app = [string]$j.artifactId
        exe = ([string]$j.launchExecutable).Replace('/', '\'); complete = [bool]$j.complete; addon = [bool]($it -and $it.mainGameItem) })
    }
  }
  foreach ($m in @(Get-ChildItem (Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests\*.item') -ErrorAction SilentlyContinue)) {
    try { $j = [IO.File]::ReadAllText($m.FullName) | ConvertFrom-Json } catch { continue }
    if (-not $j.InstallLocation) { continue }
    $dir = ([string]$j.InstallLocation).Replace('/', '\').TrimEnd('\')
    if (@($out | Where-Object { $_.dir -ieq $dir }).Count) { continue }
    [void]$out.Add([pscustomobject]@{
      name = [string]$j.DisplayName; dir = $dir; ns = [string]$j.CatalogNamespace; item = [string]$j.CatalogItemId; app = [string]$j.AppName
      exe = ([string]$j.LaunchExecutable).Replace('/', '\'); complete = (-not $j.bIsIncompleteInstall)
      addon = [bool]($j.MainGameAppName -and $j.MainGameAppName -ne $j.AppName) })
  }
  return @($out)
}

function Get-EpicLaunchUri($e) { return ('com.epicgames.launcher://apps/{0}%3A{1}%3A{2}?action=launch&silent=true' -f $e.ns, $e.item, $e.app) }
