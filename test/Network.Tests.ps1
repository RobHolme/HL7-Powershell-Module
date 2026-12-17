# These tests open TCP ports on the local machine.
BeforeAll {
    . "$PSScriptRoot/TestHelpers.ps1"
    $script:Latin1 = [System.Text.Encoding]::GetEncoding('ISO-8859-1')

    # A one-connection MLLP server running in a background runspace
    function Start-MockReceiver {
        param($Certificate, [switch]$NoAck)
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $ps = [powershell]::Create()
        $null = $ps.AddScript({
            param($listener, $certificate, $sendAck)
            $client = $listener.AcceptTcpClient()
            try {
                $client.ReceiveTimeout = 10000
                $stream = $client.GetStream()
                if ($certificate) {
                    $stream = [System.Net.Security.SslStream]::new($stream)
                    $stream.AuthenticateAsServer($certificate)
                }
                $received = [System.IO.MemoryStream]::new()
                $buffer = [byte[]]::new(4096)
                while (($count = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    $received.Write($buffer, 0, $count)
                    if ($received.ToArray() -contains 0x1C) { break }
                }
                if ($sendAck) {
                    $ack = "$([char]0x0B)MSH|^~\&|MOCK`rMSA|AA|599102`r$([char]0x1C)`r"
                    $bytes = [System.Text.Encoding]::ASCII.GetBytes($ack)
                    $stream.Write($bytes, 0, $bytes.Length)
                    $stream.Flush()
                }
                , $received.ToArray()
            }
            finally { $client.Close() }
        }).AddArgument($listener).AddArgument($Certificate).AddArgument(-not $NoAck)
        @{ Listener = $listener; Shell = $ps; Handle = $ps.BeginInvoke(); Port = $listener.LocalEndpoint.Port }
    }

    # Wait for the mock server to finish, returning the bytes it received
    function Stop-MockReceiver($Mock) {
        try {
            if ($Mock.Handle.AsyncWaitHandle.WaitOne(15000)) {
                $output = $Mock.Shell.EndInvoke($Mock.Handle)
                if ($output.Count) { , [byte[]]$output[0] }
            }
        }
        catch { }   # expected when the client rejects the TLS certificate
        finally {
            $Mock.Listener.Stop()
            $Mock.Shell.Dispose()
        }
    }

    function New-SelfSignedCertificateForTest {
        $rsa = [System.Security.Cryptography.RSA]::Create(2048)
        $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
            'CN=localhost', $rsa,
            [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $cert = $request.CreateSelfSigned([DateTimeOffset]::Now.AddDays(-1), [DateTimeOffset]::Now.AddDays(1))
        # re-import so that the private key can be used for TLS on Windows
        [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($cert.Export('Pfx', 'test'), 'test')
    }
}

Describe 'Send-HL7Message' {
    It 'sends an MLLP framed message and returns the ACK' {
        $mock = Start-MockReceiver
        $result = Send-HL7Message -LiteralPath (New-TestFile) -HostName '127.0.0.1' -Port $mock.Port
        $bytes = Stop-MockReceiver $mock
        $bytes[0] | Should -Be 0x0B
        $bytes[-2] | Should -Be 0x1C
        $bytes[-1] | Should -Be 0x0D
        $result.Status | Should -Be 'Successful'
        $result.ACKMessage[1] | Should -BeExactly 'MSA|AA|599102'
    }

    It 'reads the file using -Encoding ISO-8859-1' {
        $text = (Get-TestMessageText).Replace('DONALD', "JOS$([char]0xC9)")
        $file = New-TestFile -Text $text -Encoding $script:Latin1
        $mock = Start-MockReceiver -NoAck
        Send-HL7Message -LiteralPath $file -HostName '127.0.0.1' -Port $mock.Port -Encoding 'ISO-8859-1' -NoACK | Out-Null
        $script:Latin1.GetString((Stop-MockReceiver $mock)) | Should -Match "JOS$([char]0xC9)"
    }

    It 'reports an untrusted certificate as a TLS error' {
        $mock = Start-MockReceiver -Certificate (New-SelfSignedCertificateForTest)
        Send-HL7Message -LiteralPath (New-TestFile) -HostName '127.0.0.1' -Port $mock.Port -UseTLS -ErrorVariable err -ErrorAction SilentlyContinue |
            Should -BeNullOrEmpty
        $null = Stop-MockReceiver $mock
        $err[-1].FullyQualifiedErrorId | Should -BeLike 'TlsAuthenticationFailed*'
    }

    It 'connects to an untrusted certificate with -SkipCertificateCheck' {
        $mock = Start-MockReceiver -Certificate (New-SelfSignedCertificateForTest)
        $result = Send-HL7Message -LiteralPath (New-TestFile) -HostName '127.0.0.1' -Port $mock.Port -UseTLS -SkipCertificateCheck
        $null = Stop-MockReceiver $mock
        $result.Status | Should -Be 'Successful'
    }

    It 'reports a refused connection' {
        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $port = $listener.LocalEndpoint.Port
        $listener.Stop()
        Send-HL7Message -LiteralPath (New-TestFile) -HostName '127.0.0.1' -Port $port -ErrorVariable err -ErrorAction SilentlyContinue |
            Should -BeNullOrEmpty
        $err[-1].FullyQualifiedErrorId | Should -BeLike 'ConnectionError*'
    }
}

# Receive-HL7Message polls the keyboard, so it cannot run when console input is redirected (e.g. most CI agents)
Describe 'Receive-HL7Message' -Skip:([Console]::IsInputRedirected) {
    BeforeAll {
        function Get-FreePort {
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
            $listener.Start()
            $listener.LocalEndpoint.Port
            $listener.Stop()
        }

        function Connect-Receiver([int]$Port) {
            for ($attempt = 0; $attempt -lt 50; $attempt++) {
                try { return [System.Net.Sockets.TcpClient]::new('127.0.0.1', $Port) }
                catch { Start-Sleep -Milliseconds 200 }
            }
            throw "Nothing is listening on port $Port"
        }

        # Send a message on an open connection and return the response
        function Send-Frame($Client, [string]$Text) {
            $stream = $Client.GetStream()
            $stream.ReadTimeout = 10000
            $frame = "$([char]0x0B)$($Text.Replace("`n", "`r"))`r$([char]0x1C)`r"
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($frame)
            $stream.Write($bytes, 0, $bytes.Length)
            $buffer = [byte[]]::new(4096)
            $count = $stream.Read($buffer, 0, $buffer.Length)
            [System.Text.Encoding]::UTF8.GetString($buffer, 0, $count)
        }
    }

    BeforeEach {
        $script:Root = New-TestFolder
        $script:Archive = (New-Item -ItemType Directory -Path (Join-Path $script:Root 'a/b/archive') -Force).FullName
        $script:Port = Get-FreePort
        $script:Receiver = [powershell]::Create()
        $null = $script:Receiver.AddScript({
            param($module, $path, $port)
            Import-Module $module
            Receive-HL7Message -Path $path -Port $port -Timeout 30
        }).AddArgument($script:ModulePath).AddArgument($script:Archive).AddArgument($script:Port)
        $null = $script:Receiver.BeginInvoke()
        $script:Client = Connect-Receiver $script:Port
    }

    AfterEach {
        $script:Client.Close()
        $script:Receiver.Stop()
        $script:Receiver.Dispose()
    }

    It 'saves the message and returns an ACK' {
        Send-Frame $script:Client (Get-TestMessageText) | Should -Match 'MSA\|CA\|599102'
        $files = @(Get-ChildItem $script:Archive)
        $files.Count | Should -Be 1
        $files[0].Name | Should -Match '^\d{12}_\d{6,7}_ADT\^A01\.hl7$'
    }

    It 'keeps the file in the archive folder when MSH-9 is <Value>' -ForEach @(
        @{ Value = '..\..\test' }, @{ Value = '../../test' }
    ) {
        $null = Send-Frame $script:Client (Get-TestMessageText).Replace('ADT^A01', $Value)
        $files = @(Get-ChildItem $script:Root -Recurse -File)
        $files.Count | Should -Be 1
        $files[0].DirectoryName | Should -Be $script:Archive
        $files[0].Name | Should -Match '_______test\.hl7$'
    }

    It 'closes connections and the port when the pipeline is stopped' {
        $null = Send-Frame $script:Client (Get-TestMessageText)
        $script:Receiver.Stop()
        # readable with no data means the server closed the connection
        $script:Client.Client.Poll(5000000, [System.Net.Sockets.SelectMode]::SelectRead) | Should -BeTrue
        $script:Client.Available | Should -Be 0
        { [System.Net.Sockets.TcpClient]::new('127.0.0.1', $script:Port) } | Should -Throw
    }
}
