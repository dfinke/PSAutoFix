#Requires -Version 7.2
#Requires -Modules @{ ModuleName='PSAISuite'; ModuleVersion='0.14.0' }

$script:active = $false
function ConvertFrom-FixResponse([string]$Text) {
    try { $fix = ConvertFrom-Json -InputObject $Text -ErrorAction Stop } catch { return }
    if ($fix.explanation -isnot [string] -or $fix.command -isnot [string]) { return }
    if ($fix.intent -isnot [string] -or !$fix.intent.Trim()) { return }
    $line = $fix.command
    if (($line -and !$line.Trim()) -or $line.Length -gt 2000 -or $line -match '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]') { return }
    $errors = $null
    $tree = [System.Management.Automation.Language.Parser]::ParseInput($line, [ref]$null, [ref]$errors)
    if ($line -and ($errors.Count -or $tree.EndBlock.Statements.Count -ne 1)) { return }
    [pscustomobject]@{
        Intent = $fix.intent -replace '[\p{Cc}\p{Cf}]',' '
        Explanation = $fix.explanation -replace '[\p{Cc}\p{Cf}]',' '
        Command = $line
    }
}

# A saved copy of this reader may outlive the installation that created it.
# Consume the approval before invoking any code that might re-enter the host.
function Set-FixRunReader([string]$Line, [scriptblock]$Reader) {
    if ($script:run -or !$Line.Trim()) { return }
    $ticket = [pscustomobject]@{
        Original = $Reader
        Owner = $script:hook
        Pending = $Line
        Executed = $null
        Reader = $null
    }
    $ticket.Reader = {
        $approved = $ticket.Pending
        $ticket.Pending = $null
        $current = (Get-Item Function:PSConsoleHostReadLine -ErrorAction Ignore).ScriptBlock
        if ([object]::ReferenceEquals($current, $ticket.Reader)) {
            Set-Item Function:global:PSConsoleHostReadLine -Value $ticket.Original
        }
        if (!$approved -or ![object]::ReferenceEquals($global:PSAutoFixPromptOwner, $ticket.Owner)) {
            return & $ticket.Original
        }
        $ticket.Executed = $approved
        Write-Host $approved
        return $approved
    }.GetNewClosure()
    $script:run = $ticket
    Set-Item Function:global:PSConsoleHostReadLine -Value $ticket.Reader -ErrorAction Stop
}

function Restore-FixReader {
    if ($script:run) {
        $script:run.Pending = $null
        $current = (Get-Item Function:PSConsoleHostReadLine -ErrorAction Ignore).ScriptBlock
        if ([object]::ReferenceEquals($current, $script:run.Reader)) {
            Set-Item Function:global:PSConsoleHostReadLine -Value $script:run.Original
        }
        $script:run = $null
    }
    if ($script:editJob) {
        $script:editJob | Remove-Job -Force -ErrorAction SilentlyContinue
        $script:editLine = $null
        $script:editJob = $null
    }
}

function Request-FixAction([string]$Line) {
    if ($script:mode -eq 'Suggest' -or $Host.Name -ne 'ConsoleHost' -or
        [Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return }
    $reader = Get-Item Function:PSConsoleHostReadLine -ErrorAction Ignore
    $canEdit = $reader -and (Get-Module PSReadLine)
    $actions = if ($canEdit) { '[R] Run   [E] Edit   ' } else { '' }
    Write-Host "${actions}[C] Copy   [Enter/Esc] Dismiss" -ForegroundColor Cyan
    # Never interpret input typed during the model request as approval.
    if ([Console]::KeyAvailable) { return }
    $key = [Console]::ReadKey($true)
    if ($key.Modifiers -band ([ConsoleModifiers]::Control -bor [ConsoleModifiers]::Alt)) { return }
    switch ($key.Key) {
        C {
            try {
                Set-Clipboard -Value $Line -ErrorAction Stop
                Write-Host 'Copied.' -ForegroundColor Cyan
            } catch { Write-Warning 'Clipboard unavailable.' }
        }
        R {
            if (!$canEdit) { return }
            Set-FixRunReader $Line $reader.ScriptBlock
        }
        E {
            if (!$canEdit) { return }
            # Wait until PSReadLine has initialized its next input buffer.
            $script:editLine = $Line
            $script:editJob = Register-EngineEvent PowerShell.OnIdle -MaxTriggerCount 1 -Action {
                $buffer = $null
                $cursor = 0
                [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$buffer, [ref]$cursor)
                $suggestion = & (Get-Module PSAutoFix) { $script:editLine }
                if (!$buffer -and $suggestion) { [Microsoft.PowerShell.PSConsoleReadLine]::Insert([string]$suggestion) }
            }
        }
    }
}

function Test-FixSuppression([string]$CommandLine) {
    # ErrorRecord does not say whether the shell displayed it. Prefer skipping
    # the whole submission when it explicitly handles or redirects errors.
    if ($global:ErrorActionPreference -in 'Ignore','SilentlyContinue') { return $true }
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($CommandLine,[ref]$null,[ref]$null)
    $handler = $ast.Find({
        param($node)
        ($node -is [System.Management.Automation.Language.TryStatementAst] -and $node.CatchClauses.Count) -or
        $node -is [System.Management.Automation.Language.TrapStatementAst] -or
        ($node -is [System.Management.Automation.Language.RedirectionAst] -and $node.FromStream -in 'Error','All')
    }, $true)
    if ($handler) { return $true }
    return $CommandLine -match '(?i)(?:-(?:ea|errora\w*)[\s:]+|\$ErrorActionPreference\s*=\s*)["'']?(?:ignore|silentlycontinue|0|4)\b'
}

function Show-FailureAdvice($CommandLine, $Records, $ExitCode) {
    $details = [ordered]@{ command = $CommandLine }
    if ($Records.Count) {
        $groups = [ordered]@{}
        foreach ($record in $Records) {
            $message = $record.Exception.Message
            $id = $record.FullyQualifiedErrorId
            $key = "$id`0$message"
            if (!$groups.Contains($key)) {
                $groups[$key] = @{ id = $id; error = $message; count = 0 }
            }
            $groups[$key].count++
        }
        $details.errors = @($groups.Values)
        if ($Records.Count -gt 1) {
            Write-Host "PSAutoFix · $($Records.Count) errors ($($groups.Count) unique)" -ForegroundColor Cyan
        }
    } elseif ($ExitCode) {
        $details.nativeExitCode = $ExitCode
    }
    $payload = ConvertTo-Json $details -Compress
    if ($payload.Length -gt 4000 -or $payload -match '(?i)password|passwd|secret|token|api[-_]?key|authorization|credential|bearer |sk-[a-z0-9_-]{12,}|://[^/ ]+@') {
        Write-Host 'PSAutoFix skipped a long or potentially sensitive command or error.' -ForegroundColor Yellow
        return
    }
    Write-Host "PSAutoFix · Asking $script:model..." -ForegroundColor Cyan
    $turn = PSAISuite\Invoke-ModelTurn -Model $script:model -Instructions $script:instructions -Messages @(
        @{ role = 'user'; content = $payload }
    ) -TimeoutSec 25 -ErrorAction Stop
    $text = @(
        foreach ($item in $turn.Output) {
            if ($item.type -eq 'message') {
                foreach ($part in $item.content) { if ($part.text) { $part.text } }
            }
        }
    ) -join "`n"
    if (!$text.Trim()) { throw 'No text response' }
    $fix = ConvertFrom-FixResponse $text
    if (!$fix) {
        Write-Host ($text -replace '[\p{Cc}\p{Cf}]',' ') -ForegroundColor Yellow
        return
    }
    Write-Host "Intent · $($fix.Intent)" -ForegroundColor Cyan
    Write-Host $fix.Explanation -ForegroundColor Green
    if (!$fix.Command) { return }
    Write-Host "  $($fix.Command)" -ForegroundColor White
    Request-FixAction $fix.Command
}

$script:diagnose = {
    param([bool]$ok)
    $code = $global:LASTEXITCODE
    $snapshot = $global:Error.ToArray()
    try {
        $entry = Get-History -Count 1
        # A redraw can happen before the host consumes the one-shot Run reader.
        # Only expire a pending action once a different command has completed.
        if ($entry -and $entry.Id -ne $script:lastId) {
            $fromRun = $script:run -and $script:run.Executed -ceq $entry.CommandLine
            Restore-FixReader
            # A failed correction must not start another round of suggestions.
            if ($fromRun) { $script:lastId = $entry.Id }
        }
        if ($entry -and $entry.Id -ne $script:lastId -and $entry.ExecutionStatus -ne 'Stopped') {
            $script:lastId = $entry.Id
            # History IDs exclude errors from earlier commands even after
            # $Error.Clear() or rollover of PowerShell's bounded error list.
            $records = @(
                foreach ($record in $snapshot) {
                    if ([object]::ReferenceEquals($record, $script:previousError)) { break }
                    $info = $record.InvocationInfo
                    if ($info.HistoryId -ne $entry.Id) { continue }
                    # Successful commands can have unrelated, internal errors.
                    # Only expand detection to errors tied to the submitted text.
                    if ($ok -and (!$info.Line -or !$entry.CommandLine.Contains($info.Line.Trim()))) { continue }
                    $record
                }
            )
            if ((!$ok -or $records.Count) -and !(Test-FixSuppression $entry.CommandLine)) {
                Show-FailureAdvice $entry.CommandLine $records $code
            }
        }
    } catch {
        Write-Host "PSAutoFix couldn't get advice. Check PSAISuite, model, connection and provider key." -ForegroundColor Yellow
    } finally {
        $script:previousError = $global:Error[0]
    }
}

function New-FixPrompt($Original, $Diagnose) {
    # Each installation captures its own fallback and identity. A wrapper can
    # retain a stopped hook indefinitely, including across Stop/Start cycles.
    $installation = [pscustomobject]@{ Original = $Original; Hook = $null }
    $installation.Hook = {
        $ok = $?
        if ([object]::ReferenceEquals($global:PSAutoFixPromptOwner, $installation.Hook)) {
            & $Diagnose $ok
        }
        & $installation.Original
    }.GetNewClosure()
    $installation.Hook
}

function Start-PSAutoFix {
    <#
    .SYNOPSIS
    Ask PSAISuite for a correction when a PowerShell command fails.
    .DESCRIPTION
    Sends failed command text and error details to the selected provider.
    The session prompt stays active until Stop-PSAutoFix or module removal.
    .PARAMETER Model
    PSAISuite provider and model ID. Defaults to openai:gpt-6-luna.
    .PARAMETER Mode
    Interactive offers Run, Edit, Copy and Dismiss. Suggest only displays advice.
    .EXAMPLE
    Start-PSAutoFix -Mode Suggest
    #>
    [CmdletBinding()]
    param(
        [ValidateNotNullOrEmpty()][string]$Model = 'openai:gpt-6-luna',
        [ValidateSet('Interactive','Suggest')][string]$Mode = 'Interactive'
    )
    $script:instructions = Get-Content -LiteralPath "$PSScriptRoot/auto-fix.md" -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($script:instructions)) { throw 'The PSAutoFix prompt is empty.' }
    $script:mode = $Mode
    $script:model = $Model
    if (!$script:active) {
        $basePrompt = (Get-Item Function:prompt).ScriptBlock
        # Another copy of the module can leave a bound hook in the prompt chain.
        # Recover the underlying prompt instead of diagnosing the same error twice.
        while ($basePrompt.Module) {
            $vars = $basePrompt.Module.SessionState.PSVariable
            $saved = $vars.GetValue('installation')
            if ($saved -and [object]::ReferenceEquals($basePrompt, $saved.Hook)) {
                $next = $saved.Original
            } elseif ($basePrompt.Module.Name -eq 'PSAutoFix' -and
                      [object]::ReferenceEquals($basePrompt, $vars.GetValue('hook'))) {
                # Hook from a version that predates per-installation closures.
                $next = $vars.GetValue('original')
            } else { break }
            if ($next -isnot [scriptblock] -or [object]::ReferenceEquals($next, $basePrompt)) {
                throw 'Cannot recover the original prompt. Start a fresh PowerShell session.'
            }
            $basePrompt = $next
        }
        $script:original = $basePrompt
        $script:hook = New-FixPrompt $basePrompt $script:diagnose
        $script:lastId = (Get-History -Count 1).Id
        $script:previousError = $global:Error[0]
        Set-Item Function:global:prompt -Value $script:hook
        $global:PSAutoFixPromptOwner = $script:hook
        $script:active = $true
    }
    Write-Host "PSAutoFix on · Failed commands and errors go to $Model. Mode $Mode. Stop-PSAutoFix to disable." -ForegroundColor Cyan
}

function Stop-PSAutoFix {
    <#
    .SYNOPSIS
    Stop automatic diagnosis and restore the original PowerShell prompt.
    .EXAMPLE
    Stop-PSAutoFix
    #>
    if (!$script:active) { return }
    if ((Get-Item Function:prompt).ScriptBlock -eq $script:hook) {
        Set-Item Function:global:prompt -Value $script:original
    }
    if ([object]::ReferenceEquals($global:PSAutoFixPromptOwner, $script:hook)) {
        Remove-Variable -Scope Global -Name PSAutoFixPromptOwner
    }
    Restore-FixReader
    $script:active = $false
    $script:previousError = $null
}
$ExecutionContext.SessionState.Module.OnRemove = { Stop-PSAutoFix }
PSAISuite\Register-PSAIModelCompleter -CommandName Start-PSAutoFix
Export-ModuleMember -Function Start-PSAutoFix, Stop-PSAutoFix
