#requires -Version 7.0
param()
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\KCPS-Common.ps1"
$tool = "$PSScriptRoot\..\enable\KCPS-EnablePostSortieBucketDocking.ps1"

function New-TestWorkflow([string]$Name, [string]$Type) {
    [ordered]@{Name=$Name; Type="KancollePlayerSimulatorKai.$Type, KancollePlayerSimulatorKai"; Guid=[guid]::NewGuid().ToString()}
}
function New-TestRef($Workflow, [bool]$Ignore) {
    [ordered]@{Guid=$Workflow.Guid; Enabled=$true; IgnoreTriggerFailure=$Ignore}
}
function Assert-Test([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:assertions++
}

$assertions = 0
$results = @()
foreach ($combined in @($false, $true)) {
    foreach ($existingSalvage in @($false, $true)) {
        $name = "联合=$combined 已有捞出=$existingSalvage"
        $controller = New-TestWorkflow '总控' 'RelationalSortieWorkflow'
        $sortie = New-TestWorkflow '出击' 'SimpleSortieWorkflow'
        $sortie.Fleet = 1
        $mainDock = New-TestWorkflow '入渠' 'BasicDockingWorkflow'
        $supportDock = New-TestWorkflow '入渠（支援舰队）' 'BasicDockingWorkflow'
        $supportDock.LimitFleetValue = 48
        $other = New-TestWorkflow '其他执行单元' 'BasicSupplyWorkflow'
        $controller.DockingBeforeWorkflows = @((New-TestRef $mainDock $true), (New-TestRef $supportDock $false))
        $controller.AutoStoppedDisableWorkflows = @((New-TestRef $other $true))
        $list = @($controller, $mainDock, $sortie)
        if ($existingSalvage) {
            $salvage = New-TestWorkflow '捞出' 'BasicDockingWorkflow'
            $list += $salvage
            $controller.DockingBeforeWorkflows = @((New-TestRef $mainDock $true), (New-TestRef $salvage $true), (New-TestRef $supportDock $false))
        }
        # 支援入渠位于捞出/出击之后，强制工具在同一遍内重排并重建关联。
        $list += @($supportDock, $other)
        if ($combined) { $list += (New-TestWorkflow '组成联合舰队' 'BasicCombinedFleetWorkflow') }
        $group = [ordered]@{Name=$name; List=$list}
        $temp = Join-Path ([IO.Path]::GetTempPath()) ('kcps-bucket-regression-' + [guid]::NewGuid() + '.conf.json')
        try {
            [IO.File]::WriteAllText($temp, (Write-KcpsJson @($group)), [Text.UTF8Encoding]::new($false))
            $before = (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash
            $check = & $tool -Path $temp -CheckOnly | ConvertFrom-Json
            Assert-Test ($check.Changes -eq 1) "$name：未报告需要规范化。"
            Assert-Test ((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -eq $before) "$name：CheckOnly 改写了文件。"
            $apply = & $tool -Path $temp | ConvertFrom-Json
            Assert-Test ($apply.Changes -eq 1) "$name：首遍未更新。"
            $saved = @(Get-KcpsGroups (Read-KcpsJson $temp))[0]
            $controller = @($saved.List | Where-Object Name -eq '总控')[0]
            $refNames = @($controller.DockingBeforeWorkflows | ForEach-Object {
                $guid = $_.Guid
                @($saved.List | Where-Object { $_.Guid -eq $guid })[0].Name
            })
            $expectedNames = if ($combined) { @('组成联合舰队', '入渠', '入渠（支援舰队）', '捞出') } else { @('入渠', '入渠（支援舰队）', '捞出') }
            Assert-Test (($refNames -join '|') -eq ($expectedNames -join '|')) "$name：首遍关联顺序与最终执行单元顺序不一致。"
            Assert-Test ($controller.DockingBeforeFinishedEventThreshold -eq 3) "$name：出击前阈值应只计算三个入渠单元。"
            Assert-Test ($controller.DockingAfterWorkflows.Count -eq 1 -and $controller.DockingAfterFinishedEventThreshold -eq 1) "$name：出击后关联或阈值错误。"
            $mainRef = @($controller.DockingBeforeWorkflows | Where-Object Guid -eq $mainDock.Guid)[0]
            $supportRef = @($controller.DockingBeforeWorkflows | Where-Object Guid -eq $supportDock.Guid)[0]
            Assert-Test ($mainRef.IgnoreTriggerFailure -and -not $supportRef.IgnoreTriggerFailure) "$name：原有触发失败策略改变。"
            $savedSupport = @($saved.List | Where-Object Guid -eq $supportDock.Guid)[0]
            Assert-Test ($savedSupport.LimitFleetValue -eq 48) "$name：支援入渠舰队范围被改变。"
            $otherRef = @($controller.AutoStoppedDisableWorkflows | Where-Object Guid -eq $other.Guid)
            Assert-Test ($otherRef.Count -eq 1 -and $otherRef[0].IgnoreTriggerFailure) "$name：自动停止时的无关关联被改变。"
            Assert-Test ($controller.AutoStoppedDisableWorkflows.Count -eq 5) "$name：自动停止时未禁用全部四个入渠单元。"
            $after = (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash
            $check = & $tool -Path $temp -CheckOnly | ConvertFrom-Json
            Assert-Test ($check.Changes -eq 0) "$name：Apply 后 CheckOnly 仍有待修改项。"
            $applyAgain = & $tool -Path $temp | ConvertFrom-Json
            Assert-Test ($applyAgain.Changes -eq 0) "$name：第二遍 Apply 仍修改文件。"
            Assert-Test ((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -eq $after) "$name：稳定后的文件字节仍变化。"
            $results += [ordered]@{Test=$name; Passed=$true}
        } finally {
            if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
        }
    }
}
[ordered]@{Tests=$results.Count; Assertions=$assertions; Passed=$results.Count; Results=$results} | ConvertTo-Json -Depth 5
