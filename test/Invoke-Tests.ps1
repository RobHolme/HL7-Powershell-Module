#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
# Run all tests. The exit code is the number of failed tests.
$result = Invoke-Pester -Path $PSScriptRoot -Output Detailed -PassThru
exit $result.FailedCount
