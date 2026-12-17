BeforeAll { . "$PSScriptRoot/TestHelpers.ps1" }

Describe 'Show-HL7MessageTimeline' {
    BeforeAll {
        function New-TimedFile([string]$Folder, [string]$Name, [string]$Time) {
            New-TestFile -Folder $Folder -Name $Name -Text (Get-TestMessageText).Replace('20050110045504', $Time)
        }
    }

    It 'returns the timestamp and trigger' {
        $result = Show-HL7MessageTimeline -LiteralPath (New-TestFile)
        $result.MessageTimestamp | Should -Be ([datetime]'2005-01-10T04:55:04')
        $result.MessageTrigger | Should -BeExactly 'ADT^A01'
    }

    It 'sorts ascending, or descending with -Descending' {
        $folder = New-TestFolder
        New-TimedFile $folder 'late.hl7' '20260102000000' | Out-Null
        New-TimedFile $folder 'early.hl7' '20260101000000' | Out-Null
        (Show-HL7MessageTimeline -Path $folder).Filename | Split-Path -Leaf | Should -Be @('early.hl7', 'late.hl7')
        (Show-HL7MessageTimeline -Path $folder -Descending).Filename | Split-Path -Leaf | Should -Be @('late.hl7', 'early.hl7')
    }

    It 'applies positive time zone offsets' {
        $folder = New-TestFolder
        New-TimedFile $folder 'perth.hl7' '20260101120000+0800' | Out-Null   # 04:00 UTC
        New-TimedFile $folder 'utc.hl7' '20260101060000+0000' | Out-Null     # 06:00 UTC
        (Show-HL7MessageTimeline -Path $folder).Filename | Split-Path -Leaf | Should -Be @('perth.hl7', 'utc.hl7')
    }

    It 'warns about an invalid timestamp and continues' {
        $folder = New-TestFolder
        New-TimedFile $folder 'a_bad.hl7' '20261399000000' | Out-Null
        New-TimedFile $folder 'b_good.hl7' '20260101000000' | Out-Null
        $result = @(Show-HL7MessageTimeline -Path $folder -WarningVariable warn -WarningAction SilentlyContinue)
        $result.Count | Should -Be 1
        $warn[0].Message | Should -BeLike 'Invalid timestamp*'
    }
}

Describe 'Split-HL7BatchFile' {
    BeforeAll {
        function New-BatchFile {
            param(
                [string[]]$Message,
                [System.Text.Encoding]$Encoding = [System.Text.UTF8Encoding]::new($false)
            )
            $lines = @('FHS|^~\&', 'BHS|^~\&') + $Message + @("BTS|$($Message.Count)", 'FTS|1')
            New-TestFile -Name 'batch.hl7' -Text ($lines -join "`n").Replace("`n", "`r") -Encoding $Encoding
        }
    }

    It 'creates one file per message without the batch headers' {
        $second = (Get-TestMessageText).Replace('599102', '599103').Replace('ADT^A01', 'ADT^A08')
        $batch = New-BatchFile -Message (Get-TestMessageText), $second
        $result = @(Split-HL7BatchFile -LiteralPath $batch)
        $result.Filename | Split-Path -Leaf |
            Should -Be @('batch_1_599102_ADT_A01.hl7', 'batch_2_599103_ADT_A08.hl7')
        @(Get-Content $result[0].Filename | Where-Object { $_ }) | Should -BeExactly (Get-Content $script:TestMessage)
    }

    It 'keeps output in the batch folder when MSH-10 is <Value>' -ForEach @(
        @{ Value = '..\..\test' }, @{ Value = '../../test' }
    ) {
        $batch = New-BatchFile -Message (Get-TestMessageText).Replace('599102', $Value)
        $result = Split-HL7BatchFile -LiteralPath $batch
        Split-Path $result.Filename | Should -Be (Split-Path $batch)
        Split-Path $result.Filename -Leaf | Should -BeExactly 'batch_1_______test_ADT_A01.hl7'
    }

    It 'preserves characters with -Encoding ISO-8859-1' {
        $latin1 = [System.Text.Encoding]::GetEncoding('ISO-8859-1')
        $name = "JOS$([char]0xC9)"
        $batch = New-BatchFile -Message (Get-TestMessageText).Replace('DONALD', $name) -Encoding $latin1
        $result = Split-HL7BatchFile -LiteralPath $batch -Encoding 'ISO-8859-1'
        [System.IO.File]::ReadAllText($result.Filename, $latin1) | Should -Match $name
    }

    It 'writes nothing with -WhatIf' {
        $batch = New-BatchFile -Message (Get-TestMessageText)
        Split-HL7BatchFile -LiteralPath $batch -WhatIf | Should -BeNullOrEmpty
        @(Get-ChildItem (Split-Path $batch)).Count | Should -Be 1
    }
}
