# Runs export_tests.ms in a separate, windowless 3ds Max with the plugin from this repo.
# The 3ds Max that is open and the installed plugin are not touched. Build w3dmaxtools first.
param(
	[string]$Max = 'E:\Program Files\Autodesk\3ds Max 2023',
	[string]$Plugin = "$PSScriptRoot\..\..\bin\x64\release\max2w3d.dle"
)

$ErrorActionPreference = 'Stop'
$work = Join-Path ([IO.Path]::GetTempPath()) "max2w3d_tests_$PID"
New-Item -ItemType Directory "$work\plugin", "$work\out" | Out-Null

try {
	Copy-Item $Plugin "$work\plugin\max2w3d.dle"
	"[Directories]`r`nTest=$work\plugin`r`n" | Set-Content "$work\plugin.ini" -Encoding unicode
	$env:W3D_TEST_OUT = "$work\out"
	& "$Max\3dsmaxbatch.exe" "$PSScriptRoot\export_tests.ms" -p "$work\plugin.ini" | Out-Null
	$result = @(Get-Content "$work\out\result.txt")
	$failed = @($result -match '^(FAIL|SCRIPT ERROR)')
	$failed
	"$(@($result -match '^PASS').Count) passed, $($failed.Count) failed"
	if ($failed.Count -or $result -notcontains 'DONE') { $result; exit 1 }
}
finally {
	Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
