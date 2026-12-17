BeforeAll { . "$PSScriptRoot/TestHelpers.ps1" }

Describe 'Set-HL7Item' {
    It 'changes only the requested item' {
        $file = New-TestFile
        $result = Set-HL7Item -LiteralPath $file -ItemPosition 'PID-8' -Value 'F'
        $result.OldValue | Should -BeExactly 'M'
        $result.NewValue | Should -BeExactly 'F'
        (Get-Field $file 'PID')[8] | Should -BeExactly 'F'
        $changed = @(Compare-Object (Get-Content $script:TestMessage) (Get-Content $file))
        $changed.Count | Should -Be 2   # the old and new PID lines
    }

    It 'changes only the first repeat by default' {
        $file = New-TestFile
        Set-HL7Item -LiteralPath $file -ItemPosition 'PID-3.1' -Value 'NEWID' | Out-Null
        (Select-HL7Item -LiteralPath $file -ItemPosition 'PID-3.1').'PID-3.1' |
            Should -Be @('NEWID', '1234567890123456')
    }

    It 'changes all repeats with -UpdateAllRepeats' {
        $file = New-TestFile
        Set-HL7Item -LiteralPath $file -ItemPosition 'PID-3.1' -Value 'NEWID' -UpdateAllRepeats | Out-Null
        (Select-HL7Item -LiteralPath $file -ItemPosition 'PID-3.1').'PID-3.1' | Should -Be @('NEWID', 'NEWID')
    }

    It 'appends to the existing value' {
        $file = New-TestFile
        Set-HL7Item -LiteralPath $file -ItemPosition 'PID-5.2' -Value '-X' -AppendToExistingValue | Out-Null
        (Get-Field $file 'PID')[5] | Should -BeExactly 'DUCK^DONALD-X^D'
    }

    It 'does not copy values between files when appending' {
        $folder = New-TestFolder
        $first = New-TestFile -Folder $folder -Name 'a.hl7'
        $second = New-TestFile -Folder $folder -Name 'b.hl7' -Text (Get-TestMessageText).Replace('DONALD', 'DAISY')
        $result = Set-HL7Item -LiteralPath $first, $second -ItemPosition 'PID-5.2' -Value '-X' -AppendToExistingValue
        $result.NewValue | Should -Be @('DONALD-X', 'DAISY-X')
        (Get-Field $first 'PID')[5] | Should -BeExactly 'DUCK^DONALD-X^D'
        (Get-Field $second 'PID')[5] | Should -BeExactly 'DUCK^DAISY-X^D'
    }

    It 'does not copy values between repeats when appending' {
        $file = New-TestFile
        Set-HL7Item -LiteralPath $file -ItemPosition 'PID-3.1' -Value '-X' -AppendToExistingValue -UpdateAllRepeats | Out-Null
        (Select-HL7Item -LiteralPath $file -ItemPosition 'PID-3.1').'PID-3.1' |
            Should -Be @('10006579-X', '1234567890123456-X')
    }

    It 'does not change the file with -WhatIf' {
        $file = New-TestFile
        $before = (Get-FileHash $file).Hash
        Set-HL7Item -LiteralPath $file -ItemPosition 'PID-8' -Value 'F' -WhatIf | Out-Null
        (Get-FileHash $file).Hash | Should -Be $before
    }

    It 'does not change a file that fails the filter' {
        $file = New-TestFile
        $before = (Get-FileHash $file).Hash
        Set-HL7Item -LiteralPath $file -ItemPosition 'PID-8' -Value 'F' -Filter 'PID-5.1=MOUSE' | Should -BeNullOrEmpty
        (Get-FileHash $file).Hash | Should -Be $before
    }

    Context 'injection protection' {
        It 'rejects a value containing <Name>' -ForEach @(
            @{ Name = 'the field delimiter';  Value = 'a|b' }
            @{ Name = 'a carriage return';    Value = "a`rZZZ|1" }
            @{ Name = 'a line feed';          Value = "a`nZZZ|1" }
            @{ Name = 'an MLLP start block';  Value = "a$([char]0x0B)b" }
            @{ Name = 'an MLLP end block';    Value = "a$([char]0x1C)b" }
        ) {
            $file = New-TestFile
            $before = (Get-FileHash $file).Hash
            Set-HL7Item -LiteralPath $file -ItemPosition 'PID-8' -Value $Value -ErrorVariable err -ErrorAction SilentlyContinue |
                Should -BeNullOrEmpty
            $err[0].FullyQualifiedErrorId | Should -BeLike 'InvalidValue*'
            (Get-FileHash $file).Hash | Should -Be $before
        }

        It 'allows component delimiters' {
            $file = New-TestFile
            Set-HL7Item -LiteralPath $file -ItemPosition 'PID-5' -Value 'MOUSE^MICKEY' | Out-Null
            (Get-Field $file 'PID')[5] | Should -BeExactly 'MOUSE^MICKEY'
        }

        It 'allows the field delimiter when replacing a whole segment' {
            $file = New-TestFile
            Set-HL7Item -LiteralPath $file -ItemPosition 'DG1' -Value 'DG1|2|I9|TEST' | Out-Null
            Get-Segment $file 'DG1' | Should -BeExactly 'DG1|2|I9|TEST'
        }
    }
}

Describe 'Segment repeats of 10 or more' {
    BeforeAll {
        $obx = 1..12 | ForEach-Object { "OBX|$_|ST|CODE$_||VALUE$_" }
        $script:ObxMessage = (Get-TestMessageText) + "`n" + ($obx -join "`n")
    }

    It 'selects OBX[<N>]' -ForEach @( @{ N = 1 }, @{ N = 9 }, @{ N = 10 }, @{ N = 11 }, @{ N = 12 } ) {
        $item = "OBX[$N]-5"
        $result = Select-HL7Item -LiteralPath (New-TestFile -Text $script:ObxMessage) -ItemPosition $item
        $result.$item | Should -BeExactly "VALUE$N"
    }

    It 'edits only OBX[10]' {
        $file = New-TestFile -Text $script:ObxMessage
        Set-HL7Item -LiteralPath $file -ItemPosition 'OBX[10]-5' -Value 'CHANGED' | Out-Null
        $values = Get-Segment $file 'OBX' | ForEach-Object { $_.Split('|')[5] }
        $values[9] | Should -BeExactly 'CHANGED'
        @($values | Where-Object { $_ -eq 'CHANGED' }).Count | Should -Be 1
    }
}

Describe 'Remove-HL7Item' {
    It 'empties the item and reports the old value' {
        $file = New-TestFile
        $result = Remove-HL7Item -LiteralPath $file -ItemPosition 'PID-19'
        $result.DeletedValue | Should -BeExactly '123121234'
        (Get-Field $file 'PID')[19] | Should -BeExactly ''
    }

    It 'removes all repeats with -RemoveAllRepeats' {
        $file = New-TestFile
        Remove-HL7Item -LiteralPath $file -ItemPosition 'PID-3.1' -RemoveAllRepeats | Out-Null
        (Get-Field $file 'PID')[3] | Should -BeExactly '^^^1^MRN^1~^^^1^IHI^1'
    }

    It 'does not change the file with -WhatIf' {
        $file = New-TestFile
        $before = (Get-FileHash $file).Hash
        Remove-HL7Item -LiteralPath $file -ItemPosition 'PID-19' -WhatIf | Out-Null
        (Get-FileHash $file).Hash | Should -Be $before
    }
}
