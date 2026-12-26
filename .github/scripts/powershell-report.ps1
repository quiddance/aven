# Keep diagnostics in SARIF, including a valid empty run for clean revisions.
$ErrorActionPreference = 'Stop'
$module = Import-Module "$env:RUNNER_TEMP/PSScriptAnalyzer/PSScriptAnalyzer.psd1" -PassThru
$levels = @{ Error = 'error'; Warning = 'warning'; Information = 'note'; ParseError = 'error' }
$results = @(
    foreach ($item in (Invoke-ScriptAnalyzer -Path platforms/windows -Recurse)) {
        $path = [IO.Path]::GetRelativePath($env:GITHUB_WORKSPACE, $item.ScriptPath)
        @{
            ruleId = $item.RuleName
            level = $levels[$item.Severity.ToString()] ?? 'warning'
            message = @{ text = $item.Message }
            locations = @(@{
                physicalLocation = @{
                    artifactLocation = @{ uri = $path }
                    region = @{ startLine = [Math]::Max(1, [int]$item.Line) }
                }
            })
        }
    }
)
@{
    version = '2.1.0'
    runs = @(@{
        tool = @{ driver = @{ name = 'PSScriptAnalyzer'; version = $module.Version.ToString() } }
        results = $results
    })
} | ConvertTo-Json -Depth 12 | Set-Content -Encoding utf8 "$env:RUNNER_TEMP/reports/powershell.sarif"
