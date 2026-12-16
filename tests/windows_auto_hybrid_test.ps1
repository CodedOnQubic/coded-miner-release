# Exercise the exact resolver with deterministic detector exit codes.
# No Windows package, GPU, network or miner is needed for these cases.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$tokens=$null; $errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'run-windows.ps1'),[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
$resolver=$ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Resolve-WindowsBackend'},$true)
if (!$resolver) { throw 'Missing auto hybrid resolver' }
. ([scriptblock]::Create($resolver.Extent.Text))

function Invoke-BackendProbe([string]$Detector,[string]$Option) {
  if ($Detector -cne (Join-Path $root 'coded-backend-detect.exe')) { throw 'Unbound detector' }
  $script:called+=$Option
  if (!$script:codes.ContainsKey($Option)) { throw "Unexpected probe $Option" }
  if ($script:codes[$Option] -eq 'timeout') { throw 'detector timed out' }
  return $script:codes[$Option]
}
$checks=0
function Check([hashtable]$Codes,[string]$Expected,[string[]]$Order,[string]$Failure='',[string]$Requested='hybrid',[string]$Hash=('a'*64)) {
  $script:called=@()
  $script:codes=$Codes
  $result=$null; $message=''
  try { $result=Resolve-WindowsBackend $Requested $root $Hash }
  catch { $message=$_.Exception.Message }
  if (($Failure -and (!$message.Contains($Failure) -or $result)) -or
      (!$Failure -and ($message -or $result -cne $Expected)) -or
      (($script:called -join ',') -cne ($Order -join ','))) {
    throw "Failed $Requested ($Expected or $Failure). Result $result, error $message, probes $script:called"
  }
  $script:checks++
}
$a='--check-avx512-hybrid';$b='--check-avx2';$gpu='--check-core243-cuda'
Check @{$a=0;$gpu=0} 'avx512+cuda' @($a,$gpu)
Check @{$a=24;$b=0;$gpu=0} 'avx2+cuda' @($a,$b,$gpu)
Check @{$a=24;$b=22} '' @($a,$b) 'AVX512 or AVX2'
Check @{$a=0;$gpu=23} '' @($a,$gpu) 'compatible NVIDIA'
Check @{$a=24;$b=0;$gpu=23} '' @($a,$b,$gpu) 'compatible NVIDIA'
Check @{$a=64} '' @($a) 'detector failed'
Check @{$a='timeout'} '' @($a) 'timed out'
Check @{} '' @() 'verified Native2' 'hybrid' ''
foreach ($mode in @('auto','cuda','avx512','avx2','avx512+cuda','avx2+cuda')) {
  Check @{} $mode @() '' $mode ''
}
Write-Output "WINDOWS_BACKEND_SELECTION_PASS=$checks"

# Both entry points must accept the requested mode before any network call.
foreach ($file in @('run.ps1','run-windows.ps1')) {
  $parsed=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$tokens,[ref]$errors)
  if ($errors.Count) { throw ($errors | Out-String) }
  $backendParam=$parsed.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Backend' }
  $allowed=$backendParam.Attributes | Where-Object { $_.TypeName.Name -eq 'ValidateSet' }
  $values=@($allowed.PositionalArguments | ForEach-Object { $_.Value })
  if (($values -join ',') -cne 'auto,hybrid,avx2,avx512,cuda,avx2+cuda,avx512+cuda') { throw "Backend list drift in $file" }
}
$helperSha=(Get-FileHash -LiteralPath (Join-Path $root 'run-windows.ps1') -Algorithm SHA256).Hash.ToLowerInvariant()
$outer=Get-Content -LiteralPath (Join-Path $root 'run.ps1') -Raw
if (!$outer.Contains(('$expected='''+$helperSha+''''))) { throw 'Outer must pin the reviewed helper' }
Write-Output 'WINDOWS_BACKEND_PARAMETERS_AND_HELPER_PIN=OK'
