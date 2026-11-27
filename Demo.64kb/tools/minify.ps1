# Whitespace-only GLSL minifier: strips comments, indentation, line breaks and
# the spaces around punctuation. Renames nothing, so the output is the same
# program, only smaller. Preprocessor lines keep their own line.
#
# Usage: minify.ps1 <input.glsl> <output.glsl>
param(
    [Parameter(Mandatory)] [string] $In,
    [Parameter(Mandatory)] [string] $Out
)

$sb = New-Object System.Text.StringBuilder
$code = New-Object System.Text.StringBuilder

function Flush-Code {
    $s = $code.ToString()
    [void] $code.Clear()
    $s = $s -replace '\s+', ' '
    # Spaces round punctuation that never needs them.
    $s = $s -replace ' ?([{}()\[\];,=*/<>!&|?:]) ?', '$1'
    # Spaces round + and -, except between two signs ("a - -b" must not become "a--b").
    $s = $s -replace '(?<=[^+\- ]) ([+\-])', '$1'
    $s = $s -replace '([+\-]) (?=[^+\- ])', '$1'
    [void] $sb.Append($s.Trim())
}

foreach ($line in [System.IO.File]::ReadAllLines($In)) {
    $line = ($line -replace '//.*$', '').Trim()
    if ($line.Length -eq 0) { continue }
    if ($line.StartsWith('#')) {
        Flush-Code
        if ($sb.Length -gt 0 -and $sb[$sb.Length - 1] -ne "`n") { [void] $sb.Append("`n") }
        [void] $sb.Append(($line -replace '\s+', ' ')).Append("`n")
    } else {
        [void] $code.Append($line).Append(' ')
    }
}
Flush-Code

[System.IO.File]::WriteAllText($Out, $sb.ToString(), (New-Object System.Text.UTF8Encoding $false))
