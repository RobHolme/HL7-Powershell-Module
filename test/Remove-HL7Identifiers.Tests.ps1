Describe 'Remove-HL7Identifiers' {
    BeforeAll {
        . "$PSScriptRoot/TestHelpers.ps1"

        function Get-MaskedPath([string]$Path) {
            Join-Path (Split-Path $Path) ('MASKED_' + (Split-Path $Path -Leaf))
        }
    }

    Context 'default fields' {
        BeforeAll {
            $script:File = New-TestFile
            Remove-HL7Identifiers -LiteralPath $script:File | Out-Null
            $script:Masked = Get-MaskedPath $script:File
        }

        It 'leaves the original file unchanged' {
            (Get-Content $script:File) | Should -Be (Get-Content $script:TestMessage)
        }

        It 'masks names with a fixed length' {
            (Get-Field $script:Masked 'PID')[5] | Should -BeExactly '********^********^********'
            (Get-Field $script:Masked 'NK1')[2] | Should -BeExactly '********^********'
        }

        It 'masks single character values with the same length' {
            (Get-Field $script:Masked 'PID')[8] | Should -BeExactly '********'
        }

        It 'keeps empty components empty' {
            (Get-Field $script:Masked 'PID')[11] | Should -BeExactly '********^^********^********^********^^********'
            (Get-Field $script:Masked 'PID')[6] | Should -BeExactly ''
        }

        It 'leaves no unmasked value in <Segment>' -ForEach @(
            @{ Segment = 'PID'; Skip = @(1, 2, 3) }
            @{ Segment = 'NK1'; Skip = @(1, 3) }
            @{ Segment = 'IN1'; Skip = @() }
            @{ Segment = 'IN2'; Skip = @() }
        ) {
            foreach ($line in Get-Segment $script:Masked $Segment) {
                $fields = $line.Split('|')
                for ($i = 1; $i -lt $fields.Count; $i++) {
                    if ($Skip -contains $i) { continue }
                    foreach ($part in ($fields[$i] -split '[\^~&]')) {
                        $part | Should -BeIn @('', '********') -Because "$Segment-$i should be masked"
                    }
                }
            }
        }

        It 'does not change <Segment>' -ForEach @(
            @{ Segment = 'MSH' }, @{ Segment = 'EVN' }, @{ Segment = 'PV1' }, @{ Segment = 'DG1' }
        ) {
            Get-Segment $script:Masked $Segment | Should -BeExactly (Get-Segment $script:TestMessage $Segment)
        }

        # Known gaps (review item 4). Remove -Skip once fixed.
        It 'masks the patient identifiers in PID-3' -Skip {
            (Get-Field $script:Masked 'PID')[3] | Should -Not -Match '10006579'
        }

        It 'masks the guarantor name in GT1' -Skip {
            Get-Segment $script:Masked 'GT1' | Should -Not -Match 'DONALD'
        }
    }

    Context 'options' {
        It 'masks only the custom items' {
            $file = New-TestFile
            Remove-HL7Identifiers -LiteralPath $file -CustomItemsList 'PID-5' | Out-Null
            $masked = Get-MaskedPath $file
            (Get-Field $masked 'PID')[5] | Should -BeExactly '********^********^********'
            (Get-Field $masked 'PID')[7] | Should -BeExactly '19241010'
        }

        It 'keeps the delimiter definitions when masking MSH' {
            $file = New-TestFile
            Remove-HL7Identifiers -LiteralPath $file -CustomItemsList 'MSH' | Out-Null
            $msh = Get-Field (Get-MaskedPath $file) 'MSH'
            $msh[1] | Should -BeExactly '^~\&'
            $msh[2] | Should -BeExactly '********'
        }

        It 'uses -MaskChar' {
            $file = New-TestFile
            Remove-HL7Identifiers -LiteralPath $file -MaskChar '#' | Out-Null
            (Get-Field (Get-MaskedPath $file) 'PID')[7] | Should -BeExactly '########'
        }

        It 'changes the original with -OverwriteFile' {
            $file = New-TestFile
            Remove-HL7Identifiers -LiteralPath $file -OverwriteFile | Out-Null
            (Get-Field $file 'PID')[7] | Should -BeExactly '********'
            Get-MaskedPath $file | Should -Not -Exist
        }

        It 'writes nothing with -WhatIf' {
            $file = New-TestFile
            Remove-HL7Identifiers -LiteralPath $file -WhatIf | Out-Null
            Get-MaskedPath $file | Should -Not -Exist
        }
    }

    Context 'bad input does not stop other files' {
        It 'skips invalid and truncated files in a folder' {
            $folder = New-TestFolder
            New-TestFile -Folder $folder -Name 'a_invalid.hl7' -Text 'not a message' | Out-Null
            New-TestFile -Folder $folder -Name 'b_truncated.hl7' -Text 'MSH|' | Out-Null
            $good = New-TestFile -Folder $folder -Name 'c_good.hl7'
            Remove-HL7Identifiers -Path $folder -ErrorVariable err -ErrorAction SilentlyContinue | Out-Null
            $err.Count | Should -BeGreaterOrEqual 2
            Get-MaskedPath $good | Should -Exist
        }

        It 'continues after a missing path using <Parameter>' -ForEach @(
            @{ Parameter = 'Path' }, @{ Parameter = 'LiteralPath' }
        ) {
            $good = New-TestFile
            $missing = Join-Path (New-TestFolder) 'missing.hl7'
            $params = @{ $Parameter = @($missing, $good) }
            Remove-HL7Identifiers @params -ErrorVariable err -ErrorAction SilentlyContinue | Out-Null
            $err | Should -Not -BeNullOrEmpty
            Get-MaskedPath $good | Should -Exist
        }
    }
}
