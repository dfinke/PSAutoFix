Import-Module "$PSScriptRoot/PSAutoFix.psd1" -Force
Describe 'PSAutoFix' {
    It 'offers PSAISuite provider names' {
        $line = 'Start-PSAutoFix -Model ope'
        (TabExpansion2 $line $line.Length).CompletionMatches.CompletionText | Should -Contain 'openai:'
    }
    InModuleScope PSAutoFix {
        It 'keeps the exact proposed command separate from prose' {
            $fix = ConvertFrom-FixResponse '{"intent":"List files","explanation":"Typo","command":"Get-ChildItem -Name"}'
            $fix.Intent | Should -BeExactly 'List files'
            $fix.Command | Should -BeExactly 'Get-ChildItem -Name'
        }
        It 'requires intent and supports diagnosis without executable advice' {
            ConvertFrom-FixResponse '{"explanation":"missing intent","command":"dir"}' | Should -BeNullOrEmpty
            $fix = ConvertFrom-FixResponse '{"intent":"Convert values","explanation":"Need a type","command":""}'
            $fix.Intent | Should -Be 'Convert values'
            $fix.Command | Should -BeNullOrEmpty
        }
        It 'does not offer actions on malformed, multiline or hidden instructions' {
            foreach ($response in 'Oops','{"command":"dir"}','{"intent":"List files","explanation":"ok","command":"dir\nwhoami"}','{"intent":"List files","explanation":"ok","command":"dir; whoami"}','{"intent":"List files","explanation":"ok","command":"dir\u001b"}','{"intent":"List files","explanation":"ok","command":"dir ("}') {
                ConvertFrom-FixResponse $response | Should -BeNullOrEmpty
            }
        }
        It 'unwraps a stale prompt hook before starting again' {
            $before = (Get-Item Function:prompt).ScriptBlock
            try {
                Start-PSAutoFix
                $stale = (Get-Item Function:prompt).ScriptBlock
                Stop-PSAutoFix
                Set-Item Function:global:prompt $stale
                Start-PSAutoFix
                $script:original | Should -Be $before
            } finally {
                Stop-PSAutoFix
                Set-Item Function:global:prompt $before
            }
        }
        It 'keeps Run armed across a redraw and consumes the command once' {
            Mock Get-History { [pscustomobject]@{ Id = 42; ExecutionStatus = 'Completed' } }
            try {
                Start-PSAutoFix
                $beforeReader = (Get-Item Function:PSConsoleHostReadLine).ScriptBlock
                Set-FixRunReader 'Get-ChildItem -Name' { 'real input' }
                $savedReader = $script:run.Reader
                $null = & $script:hook
                (& $savedReader) | Should -BeExactly 'Get-ChildItem -Name'
                (& $savedReader) | Should -BeExactly 'real input'
                (& $savedReader) | Should -BeExactly 'real input'
                $script:run.Pending | Should -BeNullOrEmpty
            } finally {
                Stop-PSAutoFix
                Set-Item Function:global:PSConsoleHostReadLine $beforeReader
            }
        }
        It 'cancels a pending Run on Stop even if another reader retained it' {
            $beforeReader = (Get-Item Function:PSConsoleHostReadLine).ScriptBlock
            try {
                Start-PSAutoFix
                Set-FixRunReader 'Get-Date' { 'normal input' }
                $savedReader = $script:run.Reader
                Stop-PSAutoFix
                (& $savedReader) | Should -BeExactly 'normal input'
            } finally {
                Stop-PSAutoFix
                Set-Item Function:global:PSConsoleHostReadLine $beforeReader
            }
        }
        It 'switches modes and restores the prompt' {
            $before = (Get-Item Function:prompt).ScriptBlock
            try {
                Start-PSAutoFix
                $script:model | Should -Be "openai:gpt-6-luna"
                $script:mode | Should -Be Interactive
                Start-PSAutoFix -Mode Suggest
                $script:mode | Should -Be Suggest
            } finally { Stop-PSAutoFix }
            (Get-Item Function:prompt).ScriptBlock | Should -Be $before
        }
    }
}

Describe 'Prompt detection in a clean PowerShell session' {
    BeforeAll {
        # A real console host populates history and $? before each prompt.
        # Capture the provider payloads locally without using a network or key.
        $commands = @'
Import-Module ./PSAutoFix.psd1
# Piped stdin cannot use the interactive PSReadLine console reader.
Remove-Module PSReadLine -Force -ErrorAction Ignore
Register-ModelTurnProvider fixture {param($req) Write-Host "PAYLOAD=$($req.Messages[0].content)"; @{Output=@(@{type='message';content=@(@{text='{"intent":"List files","explanation":"demo","command":"Get-Date"}'})})} }
Start-PSAutoFix fixture:test -Mode Suggest
1..5 | % {$_ / 0}
1+1
try {throw 'caught'} catch {}
Get-Item nosuch -EA SilentlyContinue
Get-Item nosuch -ErrorAction Ignore
Get-Item nosuch 2>$null
Write-Error 'one'; Write-Error 'two'
$Error.Clear()
throw 'new failure'
throw 'fake password'
pwsh -NoProfile -Command 'exit 7'
Stop-PSAutoFix
throw 'after stop'
Start-PSAutoFix fixture:test -Mode Suggest
$savedPrompt = (Get-Item Function:prompt).ScriptBlock; function global:prompt { & $savedPrompt }
Import-Module ./PSAutoFix.psd1
Get-ChlidItem -Name plain*csv
Import-Module ./PSAutoFix.psd1 -Force
Remove-Module PSReadLine -Force -ErrorAction Ignore
Get-ChlidItem -Name inactive*csv
Start-PSAutoFix fixture:test -Mode Suggest
Get-ChlidItem -Name forced*csv
Stop-PSAutoFix
Start-PSAutoFix fixture:test -Mode Suggest
Get-ChlidItem -Name restart*csv
Import-Module ./PSAutoFix.psm1 -Force
Start-PSAutoFix fixture:test -Mode Suggest
Get-ChlidItem -Name sa*csv
Stop-PSAutoFix
Get-ChlidItem -Name stopped*csv
exit 0
'@
        Push-Location $PSScriptRoot
        try {
            $lines = $commands | pwsh -NoLogo -NoProfile -File - 2>$null
            $requests = @($lines | Where-Object { $_ -match '^PAYLOAD=' } | ForEach-Object {
                ConvertFrom-Json $_.Substring(8)
            })
        } finally { Pop-Location }
    }
    It 'handles plain and forced imports without a preceding Stop' {
        foreach ($pattern in 'plain','forced','restart') {
            @($requests | Where-Object command -eq "Get-ChlidItem -Name $pattern*csv").Count | Should -Be 1
        }
        @($requests | Where-Object command -eq 'Get-ChlidItem -Name inactive*csv').Count | Should -Be 0
    }
    It 'diagnoses once through a retained prompt wrapper and stays silent after Stop' {
        @($requests | Where-Object command -eq 'Get-ChlidItem -Name sa*csv').Count | Should -Be 1
        @($requests | Where-Object command -eq 'Get-ChlidItem -Name stopped*csv').Count | Should -Be 0
    }
    It 'shows the inferred intent from the provider' {
        $lines | Should -Contain 'Intent · List files'
    }
    It 'diagnoses the divide-by-zero pipeline once with five occurrences' {
        $requests[0].command | Should -BeExactly '1..5 | % {$_ / 0}'
        $requests[0].errors.Count | Should -Be 1
        $requests[0].errors[0].count | Should -Be 5
    }
    It 'groups distinct errors separately and recovers after clearing history of errors' {
        $requests[1].errors.Count | Should -Be 2
        $requests[2].errors[0].error | Should -Be 'new failure'
    }
    It 'excludes handled, redirected, sensitive and stale errors and preserves native failures' {
        $requests.Count | Should -Be 8
        $requests[3].nativeExitCode | Should -Be 7
    }
}
