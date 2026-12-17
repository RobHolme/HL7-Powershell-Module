Describe 'Select-HL7Item' {
    BeforeAll { . "$PSScriptRoot/TestHelpers.ps1" }

    It 'returns <Item> as <Expected>' -ForEach @(
        @{ Item = 'MSH-3';      Expected = 'AccMgr' }
        @{ Item = 'MSH-9';      Expected = 'ADT^A01' }
        @{ Item = 'MSH-10';     Expected = '599102' }
        @{ Item = 'PID-5.1';    Expected = 'DUCK' }
        @{ Item = 'PID-5.2';    Expected = 'DONALD' }
        @{ Item = 'PID-7';      Expected = '19241010' }
        @{ Item = 'PID-3[2].1'; Expected = '1234567890123456' }
        @{ Item = 'IN1[2]-2';   Expected = 'NON-PRIMARY' }
    ) {
        $result = Select-HL7Item -LiteralPath (New-TestFile) -ItemPosition $Item
        $result.$Item | Should -BeExactly $Expected
    }

    It 'returns every repeat of a repeating field' {
        $result = Select-HL7Item -LiteralPath (New-TestFile) -ItemPosition 'PID-3.1'
        $result.'PID-3.1' | Should -Be @('10006579', '1234567890123456')
    }

    It 'applies a case insensitive filter' {
        $file = New-TestFile
        Select-HL7Item -LiteralPath $file -ItemPosition 'PID-8' -Filter 'PID-5.1=duck' | Should -Not -BeNullOrEmpty
        Select-HL7Item -LiteralPath $file -ItemPosition 'PID-8' -Filter 'PID-5.1=MOUSE' | Should -BeNullOrEmpty
    }

    It 'rejects an invalid item position' {
        Select-HL7Item -LiteralPath (New-TestFile) -ItemPosition 'PID-0' -ErrorVariable err -ErrorAction SilentlyContinue |
            Should -BeNullOrEmpty
        $err[0].FullyQualifiedErrorId | Should -BeLike 'InvalidElement*'
    }
}
