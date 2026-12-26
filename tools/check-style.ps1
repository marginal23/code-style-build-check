<#
  Style check before the build (Visual Studio Pre-Build Event).

  Reads indent settings from .editorconfig and checks the C++ files of the project:
    STYLE000 - no .editorconfig with indent settings was found for a file
    STYLE001 - indent uses a tab, but .editorconfig says indent_style = space
    STYLE002 - indent of a line does not match block depth * indent_size
    STYLE003 - no single space between "while" and "("

  Errors are printed in the MSBuild format "file(line,column): error CODE: text",
  so Visual Studio shows them in the Error List. Exit code 1 stops the build
  before the compiler starts, exit code 0 lets it go on.

  Supported form of code (the agreed examples):
    - K&R braces: "{" ends the line that opens a block, "}" starts the line that closes it
    - a statement continued on the next line (for example a "<<" chain) must be
      indented deeper than its block; the exact width of such a line is not checked
  Not supported: switch/case labels, braces on their own line, multi-line macros,
  raw string literals R"(...)" and digit separators like 1'000.
  Comments and string/char literals are ignored by the while check and by brace counting.
#>
param(
  [Parameter(Mandatory = $true)]
  [string]$ProjectDir
)

$sourceExtensions = @(".cpp", ".h", ".hpp")
$skippedFolderPattern = "\\(x64|x86|Debug|Release|\.vs)\\"
$utf8Encoding = New-Object System.Text.UTF8Encoding $false

$errorCount = 0

function Write-StyleError([string]$filePath, [int]$lineNumber, [int]$columnNumber, [string]$errorCode, [string]$text) {
  [Console]::Out.WriteLine("${filePath}(${lineNumber},${columnNumber}): error ${errorCode}: $text")
  $script:errorCount = $script:errorCount + 1
}

# Returns .editorconfig files from the top-most (root = true) to the nearest one
function Find-EditorConfigFiles([string]$startDir) {
  $configFiles = New-Object System.Collections.Generic.List[string]
  $currentDir = $startDir
  while ($currentDir -ne $null -and $currentDir -ne "") {
    $configPath = Join-Path $currentDir ".editorconfig"
    if (Test-Path -LiteralPath $configPath) {
      $configFiles.Insert(0, $configPath)
      $configText = [System.IO.File]::ReadAllText($configPath, $utf8Encoding)
      if ($configText -match "(?im)^\s*root\s*=\s*true\s*$") {
        break
      }
    }

    $currentDir = Split-Path -Parent $currentDir
  }

  return $configFiles
}

# Turns an EditorConfig section glob such as *.{cpp,h} into a regular expression
function ConvertTo-GlobRegex([string]$globText) {
  $regexText = [regex]::Escape($globText)
  $regexText = $regexText -replace "\\\*\\\*", ".*"
  $regexText = $regexText -replace "\\\*", "[^/]*"
  $regexText = $regexText -replace "\\\?", "[^/]"
  $regexText = [regex]::Replace($regexText, "\\\{([^}]*)}", {
    param($braceMatch)
    "(" + ($braceMatch.Groups[1].Value -replace ",", "|") + ")"
  })
  return "^" + $regexText + "$"
}

# Reads the properties that apply to one file; nearer config files and later sections win
function Get-EditorConfigSettings([string]$filePath) {
  $settings = @{}
  $configFiles = Find-EditorConfigFiles (Split-Path -Parent $filePath)
  foreach ($configPath in $configFiles) {
    $configDir = Split-Path -Parent $configPath
    $relativePath = $filePath.Substring($configDir.Length).TrimStart("\").Replace("\", "/")
    $fileName = Split-Path -Leaf $filePath
    $isSectionMatched = $false
    $configLines = [System.IO.File]::ReadAllLines($configPath, $utf8Encoding)
    foreach ($configLine in $configLines) {
      $trimmedLine = $configLine.Trim()
      if ($trimmedLine -eq "" -or $trimmedLine.StartsWith("#") -or $trimmedLine.StartsWith(";")) {
        continue
      }

      $sectionMatch = [regex]::Match($trimmedLine, "^\[(.+)\]$")
      if ($sectionMatch.Success) {
        $globText = $sectionMatch.Groups[1].Value
        $matchTarget = $fileName
        if ($globText.Contains("/")) {
          $matchTarget = $relativePath
          $globText = $globText.TrimStart("/")
        }

        $isSectionMatched = $matchTarget -match (ConvertTo-GlobRegex $globText)
        continue
      }

      $propertyMatch = [regex]::Match($trimmedLine, "^([^=]+?)\s*=\s*(.*)$")
      if ($isSectionMatched -and $propertyMatch.Success) {
        $settings[$propertyMatch.Groups[1].Value.ToLower()] = $propertyMatch.Groups[2].Value.Trim().ToLower()
      }
    }
  }

  return $settings
}

# Removes comments and the contents of string/char literals, keeping column positions.
# Returns objects with the code text and a flag "the line starts inside a /* */ comment".
function Get-CodeLines([string[]]$sourceLines) {
  $codeLines = New-Object System.Collections.Generic.List[object]
  $isInBlockComment = $false
  for ($lineIndex = 0; $lineIndex -lt $sourceLines.Count; ++$lineIndex) {
    $sourceLine = $sourceLines[$lineIndex]
    $startsInComment = $isInBlockComment
    $codeBuilder = New-Object System.Text.StringBuilder
    $quoteChar = [char]0
    $charIndex = 0
    while ($charIndex -lt $sourceLine.Length) {
      $currentChar = $sourceLine[$charIndex]
      $nextChar = [char]0
      if ($charIndex + 1 -lt $sourceLine.Length) {
        $nextChar = $sourceLine[$charIndex + 1]
      }

      if ($isInBlockComment) {
        if ($currentChar -eq "*" -and $nextChar -eq "/") {
          $isInBlockComment = $false
          [void]$codeBuilder.Append("  ")
          $charIndex = $charIndex + 2
        } else {
          [void]$codeBuilder.Append(" ")
          ++$charIndex
        }
      } elseif ($quoteChar -ne [char]0) {
        if ($currentChar -eq "\" -and $nextChar -ne [char]0) {
          [void]$codeBuilder.Append("  ")
          $charIndex = $charIndex + 2
        } elseif ($currentChar -eq $quoteChar) {
          [void]$codeBuilder.Append($currentChar)
          $quoteChar = [char]0
          ++$charIndex
        } else {
          [void]$codeBuilder.Append(" ")
          ++$charIndex
        }
      } elseif ($currentChar -eq "/" -and $nextChar -eq "/") {
        break
      } elseif ($currentChar -eq "/" -and $nextChar -eq "*") {
        $isInBlockComment = $true
        [void]$codeBuilder.Append("  ")
        $charIndex = $charIndex + 2
      } elseif ($currentChar -eq '"' -or $currentChar -eq "'") {
        [void]$codeBuilder.Append($currentChar)
        $quoteChar = $currentChar
        ++$charIndex
      } else {
        [void]$codeBuilder.Append($currentChar)
        ++$charIndex
      }
    }

    $codeLines.Add([pscustomobject]@{
      Text = $codeBuilder.ToString()
      StartsInComment = $startsInComment
    })
  }

  return $codeLines
}

# Checks one file and prints every error found
function Test-SourceFile([string]$filePath) {
  $settings = Get-EditorConfigSettings $filePath
  $indentStyle = $settings["indent_style"]
  $indentSize = 0
  if ($settings["indent_size"] -match "^\d+$") {
    $indentSize = [int]$settings["indent_size"]
  }

  $isIndentChecked = $indentStyle -eq "space" -and $indentSize -gt 0
  if (-not $isIndentChecked) {
    Write-StyleError $filePath 1 1 "STYLE000" "no .editorconfig with indent_style = space and indent_size for this file"
  }

  $sourceLines = [System.IO.File]::ReadAllLines($filePath, $utf8Encoding)
  $codeLines = Get-CodeLines $sourceLines
  $blockDepth = 0
  $isStatementOpen = $false
  for ($lineIndex = 0; $lineIndex -lt $sourceLines.Count; ++$lineIndex) {
    $sourceLine = $sourceLines[$lineIndex]
    $codeText = $codeLines[$lineIndex].Text
    $trimmedCode = $codeText.Trim()
    $lineNumber = $lineIndex + 1
    $isPreprocessor = $trimmedCode.StartsWith("#")

    # Rule: one space between while and "(" (comments and strings are already blanked)
    $whileMatches = [regex]::Matches($codeText, "\bwhile\b(?! \()")
    foreach ($whileMatch in $whileMatches) {
      Write-StyleError $filePath $lineNumber ($whileMatch.Index + 1) "STYLE003" "put exactly one space between 'while' and '(' (course rule 26)"
    }

    # Rule: indent from .editorconfig; lines inside /* */ and empty lines are not checked
    $isIndentLine = $isIndentChecked -and $sourceLine.Trim() -ne "" -and
      -not $codeLines[$lineIndex].StartsInComment -and -not $isPreprocessor
    if ($isIndentLine) {
      $leadingSpace = [regex]::Match($sourceLine, "^[ \t]*").Value
      if ($leadingSpace.Contains("`t")) {
        Write-StyleError $filePath $lineNumber 1 "STYLE001" "tab in indent, .editorconfig says indent_style = space (course rule 2)"
      } else {
        $expectedDepth = $blockDepth
        if ($trimmedCode.StartsWith("}") -and $expectedDepth -gt 0) {
          --$expectedDepth
        }

        $expectedWidth = $expectedDepth * $indentSize
        $actualWidth = $leadingSpace.Length
        if ($isStatementOpen) {
          if ($actualWidth -le $expectedWidth) {
            Write-StyleError $filePath $lineNumber 1 "STYLE002" "continued statement must be indented deeper than $expectedWidth spaces"
          }
        } elseif ($actualWidth -ne $expectedWidth) {
          Write-StyleError $filePath $lineNumber 1 "STYLE002" "indent is $actualWidth spaces, expected $expectedWidth (indent_size = $indentSize, block depth $expectedDepth)"
        }
      }
    }

    # Update block depth and the "statement continues" flag for the next line
    $openCount = ($codeText.ToCharArray() | Where-Object { $_ -eq "{" }).Count
    $closeCount = ($codeText.ToCharArray() | Where-Object { $_ -eq "}" }).Count
    $blockDepth = [math]::Max(0, $blockDepth + $openCount - $closeCount)
    if ($isPreprocessor) {
      $isStatementOpen = $false
    } elseif ($trimmedCode -ne "") {
      $isStatementOpen = -not ($trimmedCode -match "[;{}:]$")
    }
  }
}

# Main part: check every source file of the project
if (-not (Test-Path -LiteralPath $ProjectDir)) {
  [Console]::Out.WriteLine("check-style: error STYLE000: project folder '$ProjectDir' was not found")
  exit 1
}

$sourceFiles = @(Get-ChildItem -LiteralPath $ProjectDir -Recurse -File |
  Where-Object { $sourceExtensions -contains $_.Extension.ToLower() -and $_.FullName -notmatch $skippedFolderPattern })
for ($fileIndex = 0; $fileIndex -lt $sourceFiles.Count; ++$fileIndex) {
  Test-SourceFile $sourceFiles[$fileIndex].FullName
}

if ($errorCount -gt 0) {
  [Console]::Out.WriteLine("check-style: $errorCount style error(s), build stopped before the compiler")
  exit 1
}

[Console]::Out.WriteLine("check-style: OK, $($sourceFiles.Count) file(s) checked")
exit 0
