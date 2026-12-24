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
                $script:reader = { 'original reader' }
                $script:pending = 'Get-ChildItem -Name'
                $null = & $script:hook
                (& $script:runReader) | Should -BeExactly 'Get-ChildItem -Name'
                $script:pending | Should -BeNullOrEmpty
                $script:reader | Should -BeNullOrEmpty
            } finally { Stop-PSAutoFix }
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
        $requests.Count | Should -Be 4
        $requests[3].nativeExitCode | Should -Be 7
    }
}
