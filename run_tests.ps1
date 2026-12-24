# Windows counterpart of run_tests.sh.
# Usage: run_tests.ps1 <path-to-kriol.exe> <project-root>

param(
    [Parameter(Mandatory)] [string] $Kriol,
    [Parameter(Mandatory)] [string] $Root
)

$ErrorActionPreference = 'Stop'
# The compiler writes UTF-8, and the expected messages have accents.
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

$Kriol = (Resolve-Path $Kriol).Path
$Root = (Resolve-Path $Root).Path
$Work = Join-Path ([IO.Path]::GetTempPath()) "kriol-tests-$PID"
New-Item -ItemType Directory $Work -Force | Out-Null
$EmptyInput = Join-Path $Work 'empty.stdin'
New-Item -ItemType File $EmptyInput -Force | Out-Null

$script:Passed = 0
$script:Failed = @()

# $Detail is appended to the PASS/FAIL line
function Write-Result([string] $Name, [bool] $Ok, [string] $Detail = '', [string] $Report = '') {
    if ($Ok) {
        Write-Host ("  {0,-44} PASS{1}" -f $Name, $Detail)
        $script:Passed++
    } else {
        Write-Host ("  {0,-44} FAIL{1}" -f $Name, $Detail)
        $script:Failed += $Name
        if ($Report) {
            foreach ($line in $Report.TrimEnd("`n") -split "`n") { Write-Host "      $line" }
        }
    }
}

# A test of more than one file is a folder: main.kr and the modules it imports.
function Get-Sources([string] $Dir, [string] $Extension) {
    if (-not (Test-Path $Dir)) { return @() }
    Get-ChildItem $Dir -File | Where-Object Extension -eq $Extension | Sort-Object Name
    Get-ChildItem $Dir -Directory | Sort-Object Name |
        ForEach-Object { Get-ChildItem $_.FullName -File -Filter "main$Extension" }
}

function Invoke-Kriol([string[]] $Arguments) {
    & $Kriol @Arguments *> $null
    return $LASTEXITCODE -eq 0
}

# The exit status and the combined output of one compiler run.
function Get-KriolResult([string[]] $Arguments) {
    # Windows PowerShell turns native stderr into terminating errors under 'Stop'.
    $ErrorActionPreference = 'Continue'
    $output = (& $Kriol @Arguments 2>&1 | ForEach-Object { "$_" }) -join "`n"
    return [pscustomobject]@{ Ok = ($LASTEXITCODE -eq 0); Output = $output }
}

# Runs a program on a stdin file, with 'NAME=value' pairs from $Environment set;
# whether it timed out, the exit status and both outputs.
function Invoke-Program([string] $Exe, [string] $Stdin, [string] $Environment = '') {
    $info = [Diagnostics.ProcessStartInfo]::new($Exe)
    foreach ($pair in ($Environment -split ' ' | Where-Object { $_ })) {
        $name, $value = $pair -split '=', 2
        $info.Environment[$name] = $value
    }
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    # Programs write UTF-8 bytes whatever the console code page is.
    $info.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $info.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)

    $process = [Diagnostics.Process]::Start($info)
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    try {
        $bytes = [IO.File]::ReadAllBytes($Stdin)
        $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
        $process.StandardInput.Close()
    } catch {
        # The program exited without reading all of its input.
    }

    if (-not $process.WaitForExit(5000)) {
        $process.Kill()
        $process.WaitForExit()
        return [pscustomobject]@{ TimedOut = $true; ExitCode = $null; Stdout = ''; Stderr = '' }
    }
    $process.WaitForExit()
    return [pscustomobject]@{
        TimedOut = $false
        ExitCode = $process.ExitCode
        Stdout = $stdout.Result -replace "`r`n", "`n"
        Stderr = $stderr.Result
    }
}

# The value of the first '// <key>: <value>' line of a source file.
function Get-Directive([IO.FileInfo] $Source, [string] $Key) {
    Select-String -Path $Source.FullName -Pattern "^// ${Key}: (.*)$" |
        Select-Object -First 1 | ForEach-Object { $_.Matches[0].Groups[1].Value }
}

# A fixture is read the way a program's output is read, with LF line endings.
# Git may check one out with CRLF on Windows, and the comparison is exact.
function Get-Fixture([string] $Path) {
    return [IO.File]::ReadAllText($Path) -replace "`r`n", "`n"
}

# A '<source>.stdout' fixture is the exact output the program must write.
function Test-Stdout([IO.FileInfo] $Source, [string] $Actual) {
    $fixture = "$($Source.FullName).stdout"
    return -not (Test-Path $fixture) -or ((Get-Fixture $fixture) -eq $Actual)
}

# Shows the characters that a report would otherwise not make visible.
function Show-Line([string] $Text) {
    return $Text -replace "`r", '\r' -replace "`t", '\t'
}

# The first few lines on which the output differs from the fixture.
function Get-StdoutDiff([IO.FileInfo] $Source, [string] $Actual) {
    $fixture = "$($Source.FullName).stdout"
    if (-not (Test-Path $fixture)) { return '' }
    $expected = Get-Fixture $fixture
    if ($expected -eq $Actual) { return '' }

    $want = $expected -split "`n"
    $got = $Actual -split "`n"
    $lines = @()
    for ($i = 0; $i -lt [Math]::Max($want.Count, $got.Count) -and $lines.Count -lt 10; $i++) {
        $w = if ($i -lt $want.Count) { "'$(Show-Line $want[$i])'" } else { 'no line' }
        $g = if ($i -lt $got.Count) { "'$(Show-Line $got[$i])'" } else { 'no line' }
        if ($w -ne $g) { $lines += "line $($i + 1): expected $w, got $g" }
    }
    return $lines -join "`n"
}

# Compiles a source and runs it on its stdin fixture. Reports whether it
# compiled and the compiler output, so a failure can say which step went wrong.
function Invoke-Source([IO.FileInfo] $Source) {
    $exe = Join-Path $Work 'program.exe'
    Remove-Item $exe -ErrorAction SilentlyContinue

    $fixture = "$($Source.FullName).stdin"
    $stdin = if (Test-Path $fixture) { $fixture } else { $EmptyInput }

    $compile = Get-KriolResult @($Source.FullName, '-o', $exe)
    if (-not $compile.Ok) {
        return [pscustomobject]@{ Compiled = $false; Output = $compile.Output; Run = $null }
    }
    $run = Invoke-Program $exe $stdin (Get-Directive $Source 'env')
    return [pscustomobject]@{ Compiled = $true; Output = ''; Run = $run }
}

# Why a program test failed: the compiler diagnostics, or the run's exit status,
# what it wrote to stderr and how its output differs from the fixture.
function Get-RunReport([IO.FileInfo] $Source, $Result) {
    if (-not $Result.Compiled) { return "did not compile`n$($Result.Output)" }
    if ($Result.Run.TimedOut) { return 'timed out after 5s' }

    $parts = @("exit status $($Result.Run.ExitCode)")
    if ($Result.Run.Stderr) {
        $parts += ($Result.Run.Stderr -split "`r?`n" | Select-Object -First 10) -join "`n"
    }
    $diff = Get-StdoutDiff $Source $Result.Run.Stdout
    if ($diff) { $parts += $diff }
    return $parts -join "`n"
}

function Test-CompilesAndRuns([IO.FileInfo] $Source) {
    $result = Invoke-Source $Source
    $ok = $result.Compiled -and -not $result.Run.TimedOut -and
        $result.Run.ExitCode -eq 0 -and (Test-Stdout $Source $result.Run.Stdout)
    $name = [IO.Path]::GetRelativePath($Root, $Source.FullName)
    Write-Result $name $ok '' $(if ($ok) { '' } else { Get-RunReport $Source $result })
}

# A program that must stop with a runtime error: a non-zero exit status (or the
# '// exit:' one), the '// expect:' message on stderr, and only the expected output.
function Test-StopsAsExpected([IO.FileInfo] $Source) {
    $result = Invoke-Source $Source
    $run = $result.Run
    $status = Get-Directive $Source 'exit'
    $message = Get-Directive $Source 'expect'
    $ok = $result.Compiled -and -not $run.TimedOut -and (Test-Stdout $Source $run.Stdout) -and
        $(if ($status) { $run.ExitCode -eq [int] $status } else { $run.ExitCode -ne 0 }) -and
        (-not $message -or $run.Stderr.Contains($message))
    $name = [IO.Path]::GetRelativePath($Root, $Source.FullName)
    $report = if ($ok) { '' } else { Get-RunReport $Source $result }
    if (-not $ok -and $message -and $result.Compiled -and -not $run.TimedOut -and
        -not $run.Stderr.Contains($message)) {
        $report = "$report`nexpected on stderr: $message"
    }
    Write-Result $name $ok '' $report
}

Write-Host "`n~~ Running tests ~~`n"

foreach ($source in Get-Sources (Join-Path $Root 'examples') '.kriol') {
    Test-CompilesAndRuns $source
}

foreach ($source in Get-Sources (Join-Path $Root 'tests/pass') '.kr') {
    Test-CompilesAndRuns $source
}

foreach ($source in Get-Sources (Join-Path $Root 'tests/panic') '.kr') {
    Test-StopsAsExpected $source
}

$exe = Join-Path $Work 'text.exe'
$ok = Invoke-Kriol @('--text', 'fn inisiu() { mostraln("Kualeh, Mundu!"); }', '-o', $exe)
$output = if ($ok) { & $exe } else { $null }
Write-Result 'inline source text' ($output -eq 'Kualeh, Mundu!')

foreach ($level in '0', '3') {
    $exe = Join-Path $Work 'optimized.exe'
    $ok = Invoke-Kriol @('--opt-lvl', $level, '--text', 'fn inisiu() { int[3] a = [1, 2, 3]; mostraln(a[2] / a[0]); }', '-o', $exe)
    $output = if ($ok) { & $exe } else { $null }
    Write-Result "optimization level $level" ($output -eq '3')
}

foreach ($program in 'spia_locals_survive_longjmp', 'spia_locals_survive_longjmp_outside') {
    $locals = Get-Item (Join-Path $Root "tests/pass/$program.kr")
    $exe = Join-Path $Work "$program.exe"
    $ok = Invoke-Kriol @('--opt-lvl', '3', $locals.FullName, '-o', $exe)
    $run = if ($ok) { Invoke-Program $exe $EmptyInput } else { $null }
    Write-Result "spia keeps locals at --opt-lvl 3: $program" ($ok -and -not $run.TimedOut -and $run.ExitCode -eq 0 -and
        (Test-Stdout $locals $run.Stdout))
}

$sempri = Get-Item (Join-Path $Root 'tests/pass/spia_sempri_large_local_many_exits.kr')
$exe = Join-Path $Work 'sempri.exe'
$ok = Invoke-Kriol @('--opt-lvl', '0', $sempri.FullName, '-o', $exe)
$run = if ($ok) { Invoke-Program $exe $EmptyInput } else { $null }
Write-Result 'sempri copies share locals at --opt-lvl 0' ($ok -and -not $run.TimedOut -and $run.ExitCode -eq 0 -and
    (Test-Stdout $sempri $run.Stdout))

$unhandled = 'fn f() int : Erru { lansa Erru{mensagem = "boom"}; } fn inisiu() { int x = f(); mostraln("never"); }'
$exe = Join-Path $Work 'unhandled.exe'
$ok = Invoke-Kriol @('--text', $unhandled, '-o', $exe)
Write-Result 'unhandled error compiles' $ok
$output = if ($ok) { (& $exe 2>&1) -join "`n" } else { '' }
Write-Result 'unhandled error stops the program' ($ok -and $LASTEXITCODE -ne 0 -and $output -match 'boom' -and $output -notmatch 'never')
$strictRejected = -not (Invoke-Kriol @('--strict', '--text', $unhandled, '-o', (Join-Path $Work 'strict.exe')))
Write-Result '--strict rejects warnings' $strictRejected

$strictClean = Join-Path $Root 'tests/pass/error_union_basic.kr'
$ok = Invoke-Kriol @('--strict', $strictClean, '-o', (Join-Path $Work 'strict_clean.exe'))
Write-Result '--strict accepts clean programs' $ok

$oopsCall = Join-Path $Root 'tests/pass/spia_oops_unhandled_call.kr'
$warning = Get-KriolResult @($oopsCall, '-o', (Join-Path $Work 'oops_call.exe'))
Write-Result 'unhandled call in oops warns of the return' ($warning.Output.Contains("aviso: o erro de 'falha' não é tratado, por isso é devolvido a quem chamou esta função; usa 'spia'"))
$strictRejected = -not (Invoke-Kriol @('--strict', $oopsCall, '-o', (Join-Path $Work 'oops_call_strict.exe')))
Write-Result '--strict rejects an unhandled call in oops' $strictRejected

foreach ($program in 'spia_sempri_unhandled_call_is_fatal', 'spia_sempri_unhandled_call_in_oops_is_fatal') {
    $warning = Get-KriolResult @((Join-Path $Root "tests/panic/$program.kr"), '-o', (Join-Path $Work "$program.exe"))
    Write-Result "unhandled call in sempri warns of the stop: $program" ($warning.Output.Contains("aviso: o erro de 'falha' não é tratado, por isso o programa termina se a função falhar; usa 'spia'"))
}

$deprecated = Join-Path $Root 'tests/pass/deprecated_names.kr'
$warning = Get-KriolResult @($deprecated, '-o', (Join-Path $Work 'deprecated.exe'))
foreach ($old in @(,@('mostran', 'mostraln', 5, 7))) {
    $name, $current, $lines = $old[0], $old[1], $old[2..3]
    $missing = @($lines | Where-Object { -not $warning.Output.Contains("deprecated_names.kr:${_}: aviso: '$name' está obsoleto; usa '$current'") })
    Write-Result "'$name' warns that it is now '$current'" ($missing.Count -eq 0)
}
Write-Result 'one warning per use of an old name' (([regex]::Matches($warning.Output, 'está obsoleto')).Count -eq 2)
$strictRejected = -not (Invoke-Kriol @('--strict', $deprecated, '-o', (Join-Path $Work 'deprecated_strict.exe')))
Write-Result '--strict rejects the old name' $strictRejected
$ok = Invoke-Kriol @('--strict', '--text', 'fn inisiu() { si nau { mostra("a"); } sinon { mostraln("b"); } }', '-o', (Join-Path $Work 'current_names.exe'))
Write-Result '--strict accepts mostraln' $ok

foreach ($program in 'spia_lexical', 'spia_value_error_from_callee', 'spia_sempri_catches_its_own') {
    $ok = Invoke-Kriol @('--strict', (Join-Path $Root "tests/pass/$program.kr"), '-o', (Join-Path $Work "strict_$program.exe"))
    Write-Result "--strict accepts $program" $ok
}

$outputDir = Join-Path $Work 'output'
New-Item -ItemType Directory $outputDir | Out-Null
$sentinels = @('program.o', 'program.obj', 'program.exe.obj') | ForEach-Object { Join-Path $outputDir $_ }
$sentinels | ForEach-Object { Set-Content $_ 'precious' }
$ok = Invoke-Kriol @('--text', 'fn inisiu() { mostraln("x"); }', '-o', (Join-Path $outputDir 'program'))
$untouched = -not ($sentinels | Where-Object { (Get-Content $_ -ErrorAction SilentlyContinue) -ne 'precious' })
Write-Result 'output directory left untouched' ($ok -and $untouched)

function Test-RejectedWith([string] $Name, [string] $Expected, [string[]] $Arguments) {
    $result = Get-KriolResult $Arguments
    if ($result.Ok) {
        Write-Result $Name $false ' (should have been rejected)'
    } elseif (-not $result.Output.Contains($Expected)) {
        Write-Result $Name $false " (expected: $Expected)"
    } else {
        Write-Result $Name $true
    }
}

$cliDir = Join-Path $Work 'cli'
New-Item -ItemType Directory (Join-Path $cliDir 'folder.kriol') -Force | Out-Null
$txtSource = Join-Path $cliDir 'program.txt'
Set-Content $txtSource 'fn inisiu() { mostraln("txt"); }'
$cliOut = Join-Path $cliDir 'program.exe'
Test-RejectedWith 'cli: missing input' 'falta o programa a compilar' @('-o', $cliOut)
Test-RejectedWith 'cli: file and --text together' 'um ficheiro ou --text' @($txtSource, '--text', 'fn inisiu() {}')
Test-RejectedWith 'cli: missing file' 'não existe' @((Join-Path $cliDir 'missing.kriol'))
Test-RejectedWith 'cli: directory as input' 'não é um ficheiro' @((Join-Path $cliDir 'folder.kriol'))
Test-RejectedWith 'cli: unknown extension' 'não tem a extensão de um programa Kriol' @($txtSource)
Test-RejectedWith 'cli: invalid optimization level' 'o nível de otimização tem de ser' @('--text', 'fn inisiu() {}', '--opt-lvl', '5')
Test-RejectedWith 'cli: unknown target' 'não é suportado' @('--text', 'fn inisiu() {}', '--target', 'sparc')
Test-RejectedWith 'cli: unknown option' "a opção '--sem-isto' não existe" @('--sem-isto')
Test-RejectedWith 'cli: option without a value' "falta o valor da opção '-o'" @('--text', 'fn inisiu() {}', '-o')
Test-RejectedWith 'cli: two files' 'está a mais' @((Join-Path $cliDir 'a.kriol'), (Join-Path $cliDir 'b.kriol'))
Write-Result 'cli: --version' ((& $Kriol --version) -match '^Kriol v\d+\.\d+\.\d+$')

Write-Result 'cli: --help' (((& $Kriol --help) -join "`n").Contains('Utiliza'))

$ok = Invoke-Kriol @('--ignore-extension', $txtSource, '-o', $cliOut)
$output = if ($ok) { & $cliOut } else { $null }
Write-Result 'cli: --ignore-extension' ($output -eq 'txt')

$irFile = Join-Path $cliDir 'program.ll'
$ok = Invoke-Kriol @('--emit-ir', '--text', 'fn inisiu() {}', '-o', $irFile)
Write-Result 'cli: --emit-ir writes the IR' ($ok -and (Select-String -Path $irFile -Pattern 'define' -Quiet))

# A '// expect: <text>' line names a diagnostic the compiler must report.
foreach ($source in Get-Sources (Join-Path $Root 'tests/fail') '.kr') {
    $result = Get-KriolResult @($source.FullName, '-o', (Join-Path $Work 'rejected.exe'))
    $name = [IO.Path]::GetRelativePath($Root, $source.FullName)
    $expected = Select-String -Path $source.FullName -Pattern '^// expect: (.*)$' |
        Select-Object -First 1 | ForEach-Object { $_.Matches[0].Groups[1].Value }
    if ($result.Ok) {
        Write-Result $name $false ' (should have been rejected)'
    } elseif ($expected -and -not $result.Output.Contains($expected)) {
        Write-Result $name $false " (expected: $expected)"
    } else {
        Write-Result $name $true ' (rejected)'
    }
}

Remove-Item $Work -Recurse -Force -ErrorAction SilentlyContinue

$total = $script:Passed + $script:Failed.Count
Write-Host "`n  $($script:Passed)/$total passed`n"

if ($script:Failed.Count -ne 0) {
    Write-Host "Failed tests:"
    $script:Failed | ForEach-Object { Write-Host "  - $_" }
    exit 1
}
