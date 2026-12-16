# Extract each real resolver. No package staging, network or devices.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$tokens=$null; $errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'run-windows.ps1'),[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($name in @('Resolve-WindowsChannel','Resolve-WindowsThreads')) {
  $fn=$ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
  if (!$fn) { throw "Missing $name" }
  . ([scriptblock]::Create($fn.Extent.Text))
}
$count=0
function CheckChannel($Status,$Expected,$Preference='beta',$Qa=$false) {
  $data=$Status | ConvertTo-Json -Depth 9 | ConvertFrom-Json
  try { $actual=Resolve-WindowsChannel $data $Preference $Qa } catch { $actual='refused' }
  if ($actual -cne $Expected) { throw "Got $actual expected $Expected" }
  $script:count++
}
$latest=@{channel='latest';core_profile=243;commit='a'*40}
$beta=@{channel='beta';core_profile=243;commit='a'*40;assets=@{windows=@{ok=$true;status='published'}}}
$pending=@{channel='beta';core_profile=243;assets=@{windows=@{ok=$false;status='pending'}}}
CheckChannel @{beta=$beta;windows_latest=$latest} 'beta'
CheckChannel @{beta=$beta;windows_latest=$latest} 'latest' 'latest'
CheckChannel @{beta=$pending;windows_latest=$latest} 'latest'
CheckChannel @{beta=$null;windows_latest=$latest} 'latest'
CheckChannel @{beta=@{channel='beta';assets=@{linux=@{ok=$true}}};windows_latest=$latest} 'latest'
CheckChannel @{beta=$beta;beta_disabled=@{disabled=$true;commit='a'*40};windows_latest=$latest} 'latest'
CheckChannel @{beta=$beta;beta_disabled=@{disabled='true'};windows_latest=$latest} 'refused'
CheckChannel @{beta=$beta;beta_disabled=@{disabled=$true;commit='b'*40};windows_latest=$latest} 'refused'
CheckChannel @{beta=$pending;public_latest=$latest} 'refused'
CheckChannel @{beta=$pending;windows_latest=@{core_profile=242}} 'refused'
CheckChannel @{beta=$pending;windows_latest=$latest} 'beta' 'beta' $true
CheckChannel @{beta=@{channel='beta'};windows_latest=$latest} 'refused'
# Failed or contradictory assets stay on Beta for mandatory verification/refusal.
foreach ($asset in @(@{ok=$false;status='error'},@{ok=$false;status='pending';commit='f'*40},@{ok=$true;status='pending'})) {
  CheckChannel @{beta=@{channel='beta';assets=@{windows=$asset}};windows_latest=$latest} 'beta'
}
Write-Output "WINDOWS_PREFERENCE_CHECKS=$count"
$count=0
foreach ($mode in @('auto','avx2','avx512','hybrid','avx512+cuda','avx2+cuda','cuda')) {
  foreach ($n in @(1,2,8,16,32,513,1025,2048)) {
    $want=[Math]::Max(1,$n-1)
    if ($mode -eq 'cuda') { $want=0 }
    elseif ($mode -eq 'hybrid' -or $mode.EndsWith('+cuda')) { $want=[Math]::Min(512,$want) }
    else { $want=[Math]::Min(1024,$want) }
    if ((Resolve-WindowsThreads $mode 0 $n) -ne $want) { throw "Auto $mode $n" }
    $count++
    if ($mode -ne 'cuda') {
      if ((Resolve-WindowsThreads $mode 7 $n) -ne 7) { throw "Manual $mode $n" }
      $count++
    }
  }
}
Write-Output "WINDOWS_THREAD_CHECKS=$count"
