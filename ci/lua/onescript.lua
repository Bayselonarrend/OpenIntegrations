-- Render from protected main. The branch checkout may predate this helper.
-- Each writer owns one workspace, readers must match the child pipeline.
return function(mode,suite)
    local build=mode=="build" or mode=="generate"
    local tests=mode=="build" or mode=="tests" and (suite=="os" or suite=="cli")
    if not build and not tests and mode~="package" and mode~="publish" then return "" end
    return [=[  before_script:
    - |
      $job = $env:CI_JOB_NAME
      $workspace = $null
      $seed = $false
      if ($job -in 'PublishOPM','OpiRelease' -or $job -match '^ReleaseCore_(os|cli)_(ru|en)$') {
        $workspace = $env:CI_PROJECT_DIR
        $seed = $true
      } elseif ($job -eq 'PrepareTests' -or $env:CI_JOB_STAGE -in 'core','tests') {
        $workspace = Join-Path $env:CI_BUILDS_DIR 'opi-tests'
        $seed = $job -eq 'PrepareTests'
      } elseif ($job -in 'Prepare','Commit','OpiCliCheck' -or $env:OPI_PROCESS_STEP) {
        $workspace = Join-Path $env:CI_BUILDS_DIR 'opi-main'
        $seed = $job -eq 'Prepare'
      }
      if ($workspace) {
        $gitDir = Get-Item -Force -LiteralPath (Join-Path $workspace '.git') -ErrorAction Stop
        if (!$gitDir.PSIsContainer -or $gitDir.LinkType -or $env:CI_PIPELINE_ID -notmatch '^\d+$') { throw 'Invalid OneScript workspace' }
        $root = Join-Path $gitDir.FullName 'opi-os'
        $owner = Join-Path $gitDir.FullName 'opi-os.pipeline'
        $bin = Join-Path $root 'bin'
        if ((Test-Path -LiteralPath $root) -and ((Get-Item -Force -LiteralPath $root).LinkType -or !(Test-Path -LiteralPath $owner -PathType Leaf))) { throw 'Unmanaged runtime' }
        if ($seed) {
          $source = Split-Path (Split-Path (Get-Command oscript.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source)
          if (!(Test-Path -LiteralPath "$source\lib\opm") -or $root.StartsWith($source + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid OneScript source' }
          [IO.File]::WriteAllText($owner, 'preparing')
          robocopy $source $root /MIR /IS /IT /XJ /MT:8 /R:1 /W:1 /NFL /NDL /NJH /NJS /NP
          if ($LASTEXITCODE -ge 8) { throw 'OneScript copy failed' }
          $global:LASTEXITCODE = 0
          $cli = Join-Path $bin 'oint.bat'
          [IO.File]::WriteAllLines($cli, [string[]]@('@call oscript "%~dp0..\lib\oint-cli\core\Classes\app.os" %*','@exit /b %ERRORLEVEL%'))
          [IO.File]::WriteAllText($owner, $env:CI_PIPELINE_ID)
        }
        if ([IO.File]::ReadAllText($owner) -ne $env:CI_PIPELINE_ID) { throw 'Stale OneScript runtime' }
        $env:OPI_OS_ROOT = $root
        $env:PATH = "$bin;$env:PATH"
        foreach ($tool in 'oscript.exe','opm.bat','oint.bat') {
          if ((Get-Command $tool -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source -ne (Join-Path $bin $tool)) { throw "Non-local $tool" }
        }
      }
]=]
end
