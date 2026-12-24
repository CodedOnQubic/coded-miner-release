param([Parameter(Mandatory=$true)][string]$Tar)
$ErrorActionPreference='Stop'

# Load the real package checks without entering the Windows downloader or miner.
$root=Split-Path -Parent $PSScriptRoot
$tokens=$null; $errors=$null
$script=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'run-windows.ps1'),[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($name in @('Windows-PackageCacheName','Qualification-Timeout','Sha','Read-ArchiveHashes','Check-Package')) {
  $function=$script.Find({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name},$true)
  if (!$function) { throw "Missing production function $name" }
  . ([scriptblock]::Create($function.Extent.Text))
}
$candidateVersion='v1-beta-'+('a'*40)
$candidateSha='b'*64
if ((Windows-PackageCacheName @{window_id='qa-window'} $candidateSha $candidateVersion) -cne $candidateVersion -or
    (Windows-PackageCacheName $null $candidateSha $candidateVersion) -cne $candidateSha -or
    (Windows-PackageCacheName $null '' $candidateVersion) -cne $candidateVersion) {
  throw 'Private qualification and public package cache paths disagree with their runtime.'
}
function Expect-Error($Action,[string]$Message) {
  try { & $Action } catch { if ($_ -notlike ('*'+$Message+'*')) { throw }; return }
  throw "Expected refusal $Message"
}
function Write-FixtureManifest($Manifest) {
  $Manifest | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $package 'release_manifest.json')
  $hashes=[ordered]@{}
  foreach ($file in Get-ChildItem -LiteralPath $package -Recurse -File) {
    $name=$file.FullName.Substring($package.Length+1).Replace('\','/')
    if ($name -ne 'package-sha256.json') { $hashes[$name]=$((Sha $file.FullName)) }
  }
  $hashes | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $package 'package-sha256.json')
}

$qa=$null
$scratch=Join-Path ([System.IO.Path]::GetTempPath()) ('coded windows package '+[Guid]::NewGuid().ToString('N'))
$oldPath=$env:PATH
try {
  $package=Join-Path $scratch 'coded-miner'
  $null=New-Item -ItemType Directory -Path (Join-Path $package 'python'),(Join-Path $scratch 'bin') -Force
  if (!$IsWindows) {
    $null=New-Item -ItemType SymbolicLink -Path (Join-Path $scratch 'bin/tar.exe') -Value $Tar
    $env:PATH=(Join-Path $scratch 'bin')+[IO.Path]::PathSeparator+$oldPath
  }
  $pin='a'*40
  $version='beta-'+$pin
  foreach ($name in @('python/python.exe','windows_runtime.py','windows_analytics.py','windows_process.py',
      'windows_plan.py','coded-backend-detect.exe','coded-cuda-v1306.dll','coded-public-console.py','task_bpp9000.bin',
      'windows-final-native-certificate.json')) {
    'fixture' | Set-Content -LiteralPath (Join-Path $package $name)
  }
  $manifest=@{schema='coded.windows.ant-v1306.core243.v1'; core_profile=243; release_profile='windows-ant-v1306';
    source_commit=$pin; commit=$pin; version=$version; branch='coded-miner-1.0-anthill'; publishable_source=$true;
    preparation_only=$false; publication_authorized=$false; runtime_compilation=$false; host_python_required=$false;
    population=1024; ann_bytes=34816; windows_work_state_bank_enabled=$true; work_state_bank_reader_version=3;
    cuda_abi=3; cuda_thread_selection='explicit-per-call-argument'; release_intent='native2_finalized';
    channel_activation='qualified_beta_only'; native_validation_state='PASS_OFFLINE_CALCULATION_PARITY';
    windows_native_certificate_sha256=(Sha (Join-Path $package 'windows-final-native-certificate.json'))}
  Write-FixtureManifest $manifest
  $archive=Join-Path $scratch 'package.tar.gz'
  & $Tar -czf $archive -C $scratch coded-miner
  if ($LASTEXITCODE) { throw 'Fixture archive failed' }
  $digest=Sha $archive
  $size=(Get-Item -LiteralPath $archive).Length
  Check-Package $package $pin $version $digest $size 243
  Expect-Error { Check-Package $package $pin $version ('f'*64) $size } 'exact channel archive'
  Expect-Error { Check-Package $package $pin $version '' 0 } 'native Windows package contract'

  'replaced' | Set-Content -LiteralPath (Join-Path $package 'windows_analytics.py')
  Write-FixtureManifest $manifest
  Expect-Error { Check-Package $package $pin $version $digest $size } 'hash map differs'

  $manifest.schema='coded.windows.ant-v1306.core244.v1'
  $manifest.core_profile=244; $manifest.population=128; $manifest.ann_bytes=1664
  $manifest.cuda_abi=4; $manifest.cuda_live_abi=2; $manifest.work_protocol_version=2
  function Pack-Case {
    Write-FixtureManifest $manifest
    & $Tar -czf $archive -C $scratch coded-miner
    if ($LASTEXITCODE) { throw 'Fixture archive failed' }
    $script:digest=Sha $archive
    $script:size=(Get-Item -LiteralPath $archive).Length
  }
  Pack-Case
  Check-Package $package $pin $version $digest $size 244
  Expect-Error { Check-Package $package $pin $version $digest $size 243 } 'native Windows package contract'
  foreach ($field in @('population','ann_bytes','cuda_abi','cuda_live_abi','work_protocol_version')) {
    $saved=$manifest[$field]; $manifest[$field]=0
    Pack-Case
    Expect-Error { Check-Package $package $pin $version $digest $size 244 } 'native Windows package contract'
    $manifest[$field]=$saved
  }
  $manifest.schema='coded.windows.ant-v1306.core245.v1'
  $manifest.core_profile=245
  $manifest.cuda_abi=5; $manifest.cuda_live_abi=3
  $manifest.cuda_threads=64; $manifest.cuda_default_workers=128; $manifest.hybrid_cpu_attempts=4
  $manifest.advance_threshold=3504; $manifest.window_width=8760
  Pack-Case
  Check-Package $package $pin $version $digest $size 245
  Expect-Error { Check-Package $package $pin $version $digest $size 244 } 'native Windows package contract'
  foreach ($field in @('core_profile','population','ann_bytes','cuda_abi','cuda_live_abi','work_protocol_version',
      'cuda_threads','cuda_default_workers','hybrid_cpu_attempts','advance_threshold','window_width')) {
    $saved=$manifest[$field]
    foreach ($wrong in @(0,[string]$saved)) {
      $manifest[$field]=$wrong
      Pack-Case
      Expect-Error { Check-Package $package $pin $version $digest $size 245 } 'native Windows package contract'
    }
    $manifest[$field]=$saved
  }
  $manifest.schema='coded.windows.ant-v1306.core244.v1'
  Pack-Case
  Expect-Error { Check-Package $package $pin $version $digest $size 245 } 'native Windows package contract'
  $manifest.cuda_abi=3
  $manifest.schema='coded.windows.ant-v1306.v1'
  $manifest.population=32; $manifest.ann_bytes=1088; $manifest.publication_authorized=$true
  Write-FixtureManifest $manifest
  Check-Package $package $pin $version '' 0
  Write-Output 'WINDOWS_NATIVE2_PACKAGE_CHECKS=37/37'
} finally {
  $env:PATH=$oldPath
  if (Test-Path -LiteralPath $scratch) { Remove-Item -LiteralPath $scratch -Recurse -Force }
}
