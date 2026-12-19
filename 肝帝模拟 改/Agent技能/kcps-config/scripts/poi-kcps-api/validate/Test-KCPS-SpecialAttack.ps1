#requires -Version 7.0
param()
$ErrorActionPreference = 'Stop'
$sourcePath = Join-Path $PSScriptRoot 'KCPS-ValidateConfig.ps1'
$parseTokens = $null
$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$parseTokens, [ref]$parseErrors)
if (@($parseErrors).Count -gt 0) { throw ($parseErrors | Out-String) }
foreach ($name in @('Get-KcpsFleetFormationMode', 'Get-KcpsRouteNodeBattleKind', 'Get-KcpsSpecialAttackPhaseState', 'Get-KcpsSpecialAttackPhaseHint', 'Get-KcpsSpecialAttackPlanProblems')) {
    $function = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)
    if (-not $function) { throw "Function not found: $name" }
    . ([scriptblock]::Create($function.Extent.Text))
}
# Synthetic groups below have no organize or combined-fleet workflows.
function Test-KcpsWorkflowType { param($Workflow, $TypeName) return ([string]$Workflow['Type'] -eq $TypeName) }
function Copy-Value($value) { return ($value | ConvertTo-Json -Depth 30 | ConvertFrom-Json -AsHashtable) }
function New-Node([int]$Value, [string]$Letter, [string]$Kind, [int]$EventType) {
    return @{ Value = $Value; Letter = $Letter; Kind = $Kind; BattleType = $Kind; ApiEventType = $EventType }
}
function New-Strategy([int]$Value, [int]$Formation = 1, [int]$Midnight = 1) {
    return @{ Condition = @{ Type = 1; Value = $Value }; Strategy = @{ DefaultFormation = $Formation; DefaultMidnight = $Midnight; Memo = '特殊攻击 单纵阵 梯形阵' } }
}
function New-Fixture([string]$Phase = 'Night', [switch]$Legacy) {
    $formation = if ($Phase -eq 'Day') { 4 } else { 1 }
    $plan = @{ RuleId = 'Synthetic'; RequiredPositions = @() }
    if ($Legacy) { $plan.ActivationNodeValue = 10; $plan.ActivationNode = 'Z' }
    else { $plan.ActivationNodes = @(@{ Value = 10; Letter = 'Z' }) }
    return @{
        Group = @{ List = @(@{ Type = 'Memo'; Memo = '特殊攻击计划' }) }
        Sortie = @{ Fleet = 1; Strategies = @((New-Strategy 10 $formation 2)) }
        Spec = @{ Id = 'synthetic-route'; FleetFormationMode = 'Single'; Nodes = @((New-Node 10 Z surface 5)); NoFormationNodes = @(); SpecialAttackPlan = $plan }
        SpecialAttackRuleDocument = @{ Rules = @(@{ Id = 'Synthetic'; Source = 'https://example.invalid/evidence'; LastVerifiedJst = (Get-Date).ToString('yyyy-MM-dd'); RefreshAfterDays = 30; ActivationPhase = $Phase; FormationEnums = @{ Single = @($formation) }; EnemyAllPtInert = $true; MaxActivationsPerSortie = 3 }) }
    }
}
function Add-Point($Fixture, $Node, $Strategy) {
    $Fixture.Spec.Nodes += $Node
    $Fixture.Sortie.Strategies += $Strategy
}
$results = [Collections.Generic.List[object]]::new()
function Run-Case([string]$Name, $Fixture, [bool]$ShouldPass, [string]$ExpectedProblem = '') {
    $problems = @(Get-KcpsSpecialAttackPlanProblems @Fixture)
    $passed = if ($ShouldPass) { $problems.Count -eq 0 } else { $problems.Count -gt 0 -and ($ExpectedProblem -eq '' -or ($problems -join "`n") -match $ExpectedProblem) }
    $results.Add(@{ Name = $Name; Passed = $passed; ExpectedValid = $ShouldPass; Problems = $problems })
    if (-not $passed) { Write-Output "FAIL $Name : $($problems -join ' | ')" }
}

$f = New-Fixture Day -Legacy
Run-Case 'legacy day single-node accepted' $f $true
$f = New-Fixture Night -Legacy
Run-Case 'legacy night single-node accepted' $f $true
$f = New-Fixture
foreach ($pair in @(@(1, 'A'), @(2, 'B'))) {
    Add-Point $f (New-Node $pair[0] $pair[1] night 11) (New-Strategy $pair[0] 1 1)
    $f.Spec.SpecialAttackPlan.ActivationNodes += @{ Value = $pair[0]; Letter = $pair[1] }
}
Run-Case 'three night opportunities including opening-night StopPursuit accepted' $f $true
$f = New-Fixture
foreach ($id in 1..3) {
    Add-Point $f (New-Node $id "N$id" night 11) (New-Strategy $id 1 1)
    $f.Spec.SpecialAttackPlan.ActivationNodes += @{ Value = $id; Letter = "N$id" }
}
Run-Case 'opportunity count may exceed game activation limit' $f $true
$f = New-Fixture
Add-Point $f (New-Node 1 A surface 4) (New-Strategy 1 1 1)
Run-Case 'daytime no pursuit same formation is inert for night attack' $f $true
$f = New-Fixture
Add-Point $f (New-Node 1 A surface 4) (New-Strategy 1 1 2)
Run-Case 'undeclared daytime pursuit node rejected' $f $false 'outside the declared'
$f = New-Fixture
Add-Point $f (New-Node 1 A night 11) (New-Strategy 1 1 1)
Run-Case 'undeclared opening-night node rejected despite StopPursuit' $f $false 'outside the declared'
$f = New-Fixture
Add-Point $f (New-Node 1 A airraid 10) (New-Strategy 1 1 0)
Run-Case 'modern airraid same formation is inert' $f $true
$f = New-Fixture
$f.Spec.NoFormationNodes += (New-Node 1 A resource 2)
$f.Sortie.Strategies += (New-Strategy 1 1 0)
Run-Case 'noncombat same formation is inert' $f $true
$f = New-Fixture Day
Add-Point $f (New-Node 1 A night 11) (New-Strategy 1 4 1)
Run-Case 'undeclared opening night can consume Day-labelled attack' $f $false 'outside the declared'
$f = New-Fixture Day
Add-Point $f (New-Node 1 A surface 4) (New-Strategy 1 4 1)
Run-Case 'undeclared day activation still rejected' $f $false 'outside the declared'
$f = New-Fixture Day
Add-Point $f (New-Node 1 A surface 4) (New-Strategy 1 4 1)
$f.Spec.SpecialAttackPlan.ActivationNodes += @{ Value = 1; Letter = 'A' }
Run-Case 'day plan retains single-node constraint' $f $false 'exactly one planned'
$f = New-Fixture
$f.Spec.SpecialAttackPlan.ActivationNodes[0].Value = 99
Run-Case 'unknown activation edge rejected' $f $false 'exactly one route node'
$f = New-Fixture
$f.Spec.SpecialAttackPlan.ActivationNodes[0].Letter = 'Wrong'
Run-Case 'wrong activation letter rejected' $f $false 'exactly one route node'
$f = New-Fixture
$f.Sortie.Strategies[0].Strategy.DefaultMidnight = 1
Run-Case 'declared night attack without pursuit rejected' $f $false 'phase Unavailable'
$f = New-Fixture
$f.Sortie.Strategies[0].Strategy.DefaultMidnight = 3
Run-Case 'unimplemented conditional pursuit cannot prove night phase' $f $false 'phase Unknown'
$f = New-Fixture
$f.Sortie.Strategies[0].Strategy.DefaultFormation = 2
Run-Case 'wrong activation formation rejected' $f $false 'not one of'
$f = New-Fixture
$f.Spec.SpecialAttackPlan.ActivationNodes += @{ Value = 10; Letter = 'Z' }
Run-Case 'duplicate activation edge rejected' $f $false 'duplicates'
$f = New-Fixture
$f.Spec.SpecialAttackPlan.ActivationNode = 'Other'
$f.Spec.SpecialAttackPlan.ActivationNodeValue = 2
Run-Case 'conflicting legacy and array plans rejected' $f $false 'conflicts'
$f = New-Fixture
$f.Spec.SpecialAttackPlan.ActivationNodes = @('bad-entry')
Run-Case 'malformed activation entry rejected' $f $false 'integer Value'
$f = New-Fixture
$f.Spec.Nodes[0] = New-Node 10 Z airraid 10
Run-Case 'airraid cannot be declared as night attack target' $f $false 'phase Unavailable'
$f = New-Fixture Day
$f.Spec.Nodes[0] = New-Node 10 Z night 11
Run-Case 'legacy Day-labelled attack may be planned at opening night' $f $true
$f = New-Fixture
Add-Point $f (New-Node 1 A surface 4) (New-Strategy 1 1 1)
$f.Spec.SpecialAttackPlan.SuppressionNodeValues = @(1)
Run-Case 'same-formation suppression by no pursuit is valid' $f $true
$f.Sortie.Strategies[1].Strategy.DefaultMidnight = 2
Run-Case 'suppression with possible night phase rejected' $f $false 'suppression node'
$f = New-Fixture Day
Add-Point $f (New-Node 1 A pt 4) (New-Strategy 1 4 1)
$f.Spec.SpecialAttackPlan.InertSameFormationNodes = @(@{ Value = 1; Reason = 'EnemyAllPT' })
Run-Case 'verified PT inert exception preserved' $f $true
$f.SpecialAttackRuleDocument.Rules[0].EnemyAllPtInert = $false
Run-Case 'unverified PT exception rejected' $f $false 'does not prove'
$f = New-Fixture
Add-Point $f (New-Node 1 A airbattle 7) (New-Strategy 1 1 2)
Run-Case 'airbattle pursuing at undeclared point rejected' $f $false 'outside the declared'
$f.Sortie.Strategies[1].Strategy.DefaultMidnight = 1
Run-Case 'airbattle without pursuit is inert for night attack' $f $true
$f = New-Fixture Day
Add-Point $f (New-Node 1 A airbattle 7) (New-Strategy 1 4 2)
Run-Case 'airbattle pursuit can consume Day-labelled attack' $f $false 'outside the declared'
$f.Sortie.Strategies[1].Strategy.DefaultMidnight = 1
Run-Case 'airbattle without pursuit has no shelling attack phase' $f $true
$f = New-Fixture
$f.SpecialAttackRuleDocument.Rules[0].LastVerifiedJst = (Get-Date).AddDays(-31).ToString('yyyy-MM-dd')
Run-Case 'stale evidence still rejected' $f $false 'stale'
$f = New-Fixture
$f.Spec.Nodes[0] = New-Node 10 Z unknown 999
Run-Case 'unknown phase cannot prove activation' $f $false 'phase Unknown'
$f = New-Fixture
$f.Sortie.Strategies[0].Strategy.Memo = '单纵阵'
Run-Case 'activation memo still requires special attack' $f $false 'does not document'

foreach ($invalidApi in @($null, '', 'invalid')) {
    $label = if ($null -eq $invalidApi) { 'null' } elseif ($invalidApi -eq '') { 'empty' } else { 'invalid' }
    $f = New-Fixture
    $f.Spec.Nodes[0] = @{ Value = 10; Letter = 'Z'; Kind = 'night'; ApiEventType = $invalidApi }
    $f.Sortie.Strategies[0].Strategy.DefaultMidnight = 1
    Run-Case "known night Kind with $label event type remains night" $f $true
    $f = New-Fixture
    Add-Point $f @{ Value = 1; Letter = 'A'; Kind = 'unknown'; ApiEventType = $invalidApi } (New-Strategy 1 1 1)
    Run-Case "unknown Kind with $label event type cannot suppress activation" $f $false 'outside the declared'
}
$f = New-Fixture
$f.Spec.NoFormationNodes += @{ Value = 1; Letter = 'A'; Kind = 'waypoint-select' }
$f.Sortie.Strategies += (New-Strategy 1 1 0)
Run-Case 'waypoint-select is a known noncombat kind' $f $true

$summary = @{ Count = $results.Count; Passed = @($results | Where-Object Passed).Count; Failed = @($results | Where-Object { -not $_.Passed }).Count; Results = @($results.ToArray()) }
$summary | ConvertTo-Json -Depth 20
if ($summary.Failed -gt 0) { throw "$($summary.Failed) special-attack tests failed." }
