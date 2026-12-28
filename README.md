# PSAutoFix

[![Tests](https://github.com/dfinke/PSAutoFix/actions/workflows/tests.yml/badge.svg)](https://github.com/dfinke/PSAutoFix/actions/workflows/tests.yml)

[![Watch the PSAutoFix video demo](docs/images/psautofix-video.png)](https://youtu.be/Tq5P43qsKjg)

[Watch the PSAutoFix video demo on YouTube](https://youtu.be/Tq5P43qsKjg)

**From red text to a suggested fix, right at your PowerShell prompt.**

Run a command as usual. If it fails, PSAutoFix asks your selected model what you
were trying to do, what went wrong and how to fix it. You decide what runs.

## Fix a typo without retyping the command

You want the names of files matching `sa*csv`, but two letters in
`Get-ChlidItem` are out of order. PSAutoFix shows what it thinks you meant
and lets you review the correction before you run it.

![PSAutoFix suggests Get-ChildItem -Name sa*csv and the corrected command lists three matching files.](docs/images/cmdlet-typo.png)

Pressing **R** runs `Get-ChildItem -Name sa*csv`. The correction keeps both
`-Name` and the wildcard, so you get just the three filenames.

## Diagnose three errors in one pipeline

What happens when only some values convert to integers? PSAutoFix groups
three distinct failures into one request. The model spots two nonnumeric
strings and a number too large for `Int32`.

![PSAutoFix suggests a per-value try/catch for an Int32 conversion. The pipeline returns 100 and 42 and reports the three invalid inputs.](docs/images/int32-pipeline.png)

The red lines are intentional. The suggested `try/catch` keeps the `[int]`
conversion, sends `100` and `42` down the pipeline, and reports each rejected
value on the error stream. You can see exactly which inputs need attention.

## Install from the PowerShell Gallery

Use PowerShell 7.2+ with PSReadLine 2.2+ and a provider key.
The default model is `openai:gpt-6-luna`. Set `OPENAI_API_KEY` or
`OpenAIKey` in the environment before starting. **While enabled, failed
commands and error details are sent automatically to the selected provider.**
Use sample data first. Model calls may incur charges.

```powershell
Install-Module PSAutoFix -Scope CurrentUser
Start-PSAutoFix
```

Now try this deliberate typo on its own line.

```powershell
Get-ChlidItem -Name
```

Press **R** to run the correction or **E** to adjust it. Use
`Stop-PSAutoFix` to restore your prompt. Nothing changes in your profile.

Try a parsing mistake with the data inline so the model can see the delimiter.

```powershell
'name;duration_ms','build;4200' | ConvertFrom-Csv | Select-Object -ExpandProperty duration_ms -ErrorAction Stop
```

## Choose an action

Interactive mode is the default. Read the whole proposed command before
pressing a key. Suggestions can be wrong and run with your permissions.

| Key | Result |
| --- | --- |
| R | Run the displayed command once in your current shell |
| E | Load the command into the next PSReadLine prompt for editing |
| C | Copy just the command to the clipboard |
| Enter or Esc | Dismiss without running anything |

Run and Edit require PSReadLine in ConsoleHost. After Edit, give the buffer
a moment to populate. If you start typing immediately your input takes priority.
Input queued while waiting for the model skips the menu. Malformed or multiline
suggestions are display-only. A syntax check cannot establish safety. If a correction run with R fails, PSAutoFix returns to the prompt without automatically diagnosing it again.

For the original display-only behavior use `Start-PSAutoFix -Mode Suggest`.
Use `Start-PSAutoFix -Mode Interactive` to switch back. Supply your model again
when changing modes if you want to keep a non-default model.

## Models

Try Tab after `Start-PSAutoFix -Model ope` or `Start-PSAutoFix -Model openai:gpt-`.
PSAISuite supplies the catalog. Completion can contact the provider and may
list providers without an Invoke-ModelTurn handler. PSAISuite 0.14.0 checks
OpenAIKey for OpenAI completion even though requests accept OPENAI_API_KEY too.

To change models, run
`Start-PSAutoFix -Model 'openai:gpt-6-luna'` with another PSAISuite
Invoke-ModelTurn model ID. Stop with `Stop-PSAutoFix` or remove the module.
No profile changes are required.

## What leaves the session

While enabled, failures automatically send the latest history entry, plus the
new error messages, IDs and occurrence counts or native exit code, to the provider. Requests can
cost money. A simple filter skips some sensitive patterns and long payloads.
It cannot reliably identify secrets. Stop the hook before working with private
data. No scrollback, variable inspection, automatic command execution or automatic retries.

## Limits

The hook checks `$?` and fresh errors matching the current history entry.
For example, `1..5 | % { $_ / 0 }` produces one request with five occurrences
even when the pipeline reports success. When the command succeeds, an error
must also match the submitted source text. This can miss errors inside functions
or scripts. Commands with explicit catch/trap blocks, error redirection, or
common suppression options are skipped as a whole. PowerShell does not record
whether every error was displayed, so detection is best effort. History may omit parser errors. Native
stderr is not captured. Requests hold the prompt while waiting for a response
(25-second request timeout). Custom prompts that read `$?` may show an
incorrect success indicator because the hook runs first.

## Tuning the diagnosis

Edit [auto-fix.md](auto-fix.md) and run `Start-PSAutoFix` again to reload
the instructions. Keep the three JSON fields described in the file. Check the
inferred intent before accepting a fix. An empty command displays the diagnosis
without the action menu.

## License

PSAutoFix is available under the [MIT License](LICENSE).

## Development

Run these checks from the repository root with Pester 5. The suite uses a
local fixture provider and requires no model credentials.

```powershell
Test-ModuleManifest ./PSAutoFix.psd1
Invoke-Pester ./PSAutoFix.Tests.ps1 -Output Detailed
```

See the [changelog](CHANGELOG.md) for release history.
