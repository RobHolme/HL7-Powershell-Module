# Shared setup and helper functions. Dot-sourced from BeforeAll in each test file.

$script:ModulePath = Join-Path $PSScriptRoot '../module/hl7tools/hl7tools.psd1'
$script:TestMessage = Join-Path $PSScriptRoot 'data/test.hl7'

Import-Module $script:ModulePath -Force -ErrorAction Stop

# Create an empty folder under TestDrive. Returns a full file system path.
function New-TestFolder {
    $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    (New-Item -ItemType Directory -Path $folder).FullName
}

# The test message as a single string with LF line endings
function Get-TestMessageText {
    (Get-Content -LiteralPath $script:TestMessage) -join "`n"
}

# Write a message (default: the test message) to a new file and return its path
function New-TestFile {
    param(
        [string]$Text = (Get-TestMessageText),
        [string]$Folder = (New-TestFolder),
        [string]$Name = 'test.hl7',
        [System.Text.Encoding]$Encoding = [System.Text.UTF8Encoding]::new($false)
    )
    $path = Join-Path $Folder $Name
    [System.IO.File]::WriteAllText($path, $Text, $Encoding)
    $path
}

# All segments with the given name from a file, as strings
function Get-Segment {
    param([string]$Path, [string]$Name)
    @(Get-Content -LiteralPath $Path | Where-Object { $_.StartsWith("$Name|") })
}

# Fields of the first matching segment. For segments other than MSH, index n is field n.
function Get-Field {
    param([string]$Path, [string]$Segment)
    # @() is needed: a single matching line is otherwise returned as a string, not an array
    @(Get-Segment $Path $Segment)[0].Split('|')
}
