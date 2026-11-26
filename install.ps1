# Installs the "team" command for the current user. No admin rights needed.
# It copies three files into %USERPROFILE%\.agent-team and adds that folder to your user PATH.
$ErrorActionPreference = 'Stop'
$repo = 'ThinkScale-Studios/agent-team'
$target = Join-Path $HOME '.agent-team'
$work = Join-Path ([IO.Path]::GetTempPath()) ("agent-team-" + [Guid]::NewGuid().ToString('N'))

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Force $work | Out-Null
    $zip = Join-Path $work 'repo.zip'
    Invoke-WebRequest -Uri "https://github.com/$repo/archive/refs/heads/main.zip" -OutFile $zip -UseBasicParsing
    Expand-Archive -LiteralPath $zip -DestinationPath $work
    $source = Get-ChildItem -LiteralPath $work -Directory | Select-Object -First 1
    New-Item -ItemType Directory -Force $target | Out-Null
    # The script is not named team.ps1, so that typing "team" runs team.cmd under any execution policy
    foreach ($file in 'team-main.ps1', 'team.cmd', 'team.example.json') {
        Copy-Item -LiteralPath (Join-Path $source.FullName $file) -Destination $target -Force
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

# Add to the user PATH, keeping the existing value exactly as it is
$key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
try {
    $old = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    if (($old -split ';') -notcontains $target) {
        $kind = if ($key.GetValueNames() -contains 'Path') { $key.GetValueKind('Path') } else { [Microsoft.Win32.RegistryValueKind]::ExpandString }
        $new = if ($old) { $old.TrimEnd(';') + ';' + $target } else { $target }
        $key.SetValue('Path', $new, $kind)
    }
} finally { $key.Close() }
# Tells Windows the environment changed, so new terminals see the new PATH
[Environment]::SetEnvironmentVariable('AGENT_TEAM_PATH_REFRESH', $null, 'User')
if (($env:Path -split ';') -notcontains $target) { $env:Path = "$env:Path;$target" }

Write-Host "Installed. Run 'team' to get started." -ForegroundColor Green
