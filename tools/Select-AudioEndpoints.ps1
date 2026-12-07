# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Development-stage interactive selection; does not persist or apply the result.
[CmdletBinding()]
param([ValidateSet('auto','ru','en')][string]$Language = 'auto')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
. (Join-Path $PSScriptRoot '..\src\VbCableSetup.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioEndpoints.ps1')
. (Join-Path $PSScriptRoot '..\src\EndpointSelection.ps1')
$geo = $null
if ($Language -eq 'auto') { try { $geo = (Get-WinHomeLocation -ErrorAction Stop).GeoId } catch {} }
$Language = Get-VbCableSetupLanguage -Language $Language -GeoId $geo
$messages = Get-Content -LiteralPath (Join-Path $PSScriptRoot "..\locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json

function Read-EndpointChoice {
    param([object[]]$Items, [string]$Prompt)
    for ($i=0; $i -lt $Items.Count; $i++) {
        $item = $Items[$i]
        $name = if ($item.Name) { $item.Name } else { $messages.EndpointUnnamed }
        Write-Host ('  {0}. {1} [{2} ch / {3} Hz]' -f ($i+1),$name,$item.MixChannels,$item.MixRate)
        # IDs shown for diagnosis and duplicate-name disambiguation, never typed.
        Write-Host ('     {0}' -f $item.Id)
    }
    while ($true) {
        $index = Get-EndpointChoiceIndex -Answer (Read-Host $Prompt) -Count $Items.Count
        if ($index -eq -1) { return $null }
        if ($index -ge 0) { return $Items[$index] }
        Write-VbCableStatus WARN $messages.EndpointInvalidChoice
    }
}

try {
    $rows = @(Get-AudioEndpointInventory)
    $c = Get-AudioEndpointCandidates -Inventory $rows
    if ($c.State -ne 'Ready') {
        Write-VbCableStatus WARN $messages.($c.State)
        exit 2
    }
    if ($c.UncertainOutputCount -gt 0) {
        Write-VbCableStatus WARN ($messages.EndpointUnknownOutputWarning -f $c.UncertainOutputCount)
    }
    $choice = Get-VbCableRenderChoice -Candidates $c.Render
    if ($choice.Candidates.Count -eq 0) {
        Write-VbCableStatus WARN $messages.EndpointRegularRenderMissing
        exit 2
    }
    if ($choice.Automatic) {
        $render = $choice.Selected
        Write-VbCableStatus INFO ($messages.EndpointRenderAutomatic -f $render.Name)
    }
    else {
        Write-VbCableStatus INFO $messages.EndpointRenderExplanation
        $render = Read-EndpointChoice -Items $choice.Candidates -Prompt $messages.EndpointRenderPrompt
    }
    if ($null -eq $render) { Write-VbCableStatus INFO $messages.Declined; exit 3 }
    if ($c.Output.Count -eq 1) { $output = $c.Output[0] }
    else { $output = Read-EndpointChoice -Items $c.Output -Prompt $messages.EndpointOutputPrompt }
    if ($null -eq $output) { Write-VbCableStatus INFO $messages.Declined; exit 3 }
    # The snapshot is not a permanent guarantee: later configuration must revalidate IDs.
    Write-VbCableStatus OK ($messages.EndpointSelected -f $render.Name,$c.Capture.Name,$output.Name)
    Write-VbCableStatus INFO $messages.EndpointPrivacyPending
    Write-VbCableStatus INFO $messages.EndpointSelectionOnly
    [pscustomobject]@{
        State='Selected'; RenderId=$render.Id; CaptureId=$c.Capture.Id; OutputId=$output.Id
        CaptureAccess='NotChecked'
    } | ConvertTo-Json -Depth 3
    exit 0
}
catch {
    Write-VbCableStatus ERROR ($messages.Error -f $_.Exception.Message)
    exit 1
}
