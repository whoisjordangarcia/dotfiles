# Persist the Python setup for new shells. Called by setup.sh in this directory.
$dir = $env:PY_DIR_WIN
if (-not $dir) { throw 'PY_DIR_WIN is not set' }

# Prepend the install directory to the user PATH unless it is already there.
$path = [Environment]::GetEnvironmentVariable('Path', 'User')
if (($path -split ';') -notcontains $dir) {
	[Environment]::SetEnvironmentVariable('Path', ($dir + ';' + $path), 'User')
	Write-Output "Added $dir to the user PATH"
}

# Python on Windows defaults to the ANSI codepage, so any script that prints a non-ASCII character crashes.
if ([Environment]::GetEnvironmentVariable('PYTHONUTF8', 'User') -ne '1') {
	[Environment]::SetEnvironmentVariable('PYTHONUTF8', '1', 'User')
	Write-Output 'Set PYTHONUTF8=1 for this user'
}
