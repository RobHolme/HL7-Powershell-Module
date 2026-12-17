# hl7tools tests

Layout expected:

    <parent>/
        module/hl7tools/hl7tools.psd1   (compiled module)
        tests/                          (this folder)

Requires Pester 5 (`Install-Module Pester -MinimumVersion 5.0 -Force -SkipPublisherCheck`).

    pwsh -File tests/Invoke-Tests.ps1

* The expected results assume the fixed source files have been built.
* Tests marked `-Skip` cover known, unfixed defects (append across files, PID-3 and GT1 masking).
* `Receive-HL7Message` tests need an interactive console and are skipped if input is redirected.
  Don't press ESC while they run.
* Manual check: run `Receive-HL7Message`, press ESC, then start it again on the same port.
* Tests work on copies in Pester's TestDrive; `data/test.hl7` is not modified.
