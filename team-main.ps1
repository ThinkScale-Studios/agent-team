# agent-team: set up a Windows machine and start a team of Claude Code agents in herdr.
#   team          install what is missing, update the code, run your commands, start the agents
#   team check    show what "team" would do, without changing anything
#   team leave    list work that exists only on this computer
# Everything specific to you lives in your config file: %USERPROFILE%\.team.json
param([ValidateSet('up', 'check', 'leave')][string]$Action = 'up')

$ErrorActionPreference = 'Continue'
$dryRun = $Action -eq 'check'
$problems = New-Object System.Collections.ArrayList

function Write-Section($text) { Write-Host "`n== $text" -ForegroundColor Cyan }
function Add-Problem($text) { [void]$problems.Add($text); Write-Host "  $text" -ForegroundColor Yellow }
function Stop-WithMessage($text) { Write-Host $text -ForegroundColor Red; exit 1 }
function Test-Command($name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }
# In check mode, says what would happen and returns $false
function Test-Apply($description) {
    if ($dryRun) { Write-Host "  would $description"; return $false }
    Write-Host "  $description"; return $true
}
function Update-SessionPath {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

# ---- config ----
$configPath = if ($env:TEAM_CONFIG) { $env:TEAM_CONFIG } else { Join-Path $HOME '.team.json' }
if (-not (Test-Path -LiteralPath $configPath)) {
    $example = Join-Path $PSScriptRoot 'team.example.json'
    if ($dryRun -or -not (Test-Path -LiteralPath $example)) { Stop-WithMessage "No config found at $configPath" }
    Copy-Item -LiteralPath $example -Destination $configPath
    Write-Host "Created $configPath. Edit it for your repos, save, then run 'team' again." -ForegroundColor Yellow
    Start-Process notepad.exe $configPath
    exit 0
}
try { $config = Get-Content -LiteralPath $configPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }
catch { Stop-WithMessage "Could not read $configPath. $($_.Exception.Message)" }
if (-not $config.root) { Stop-WithMessage "Set `"root`" in $configPath to the folder that holds your repos." }
$root = ($config.root -replace '^~', $HOME) -replace '/', '\'
$root = [IO.Path]::GetFullPath($root).TrimEnd('\')

function Get-RepoFolders {
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    @(Get-ChildItem -LiteralPath $root -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName '.git') })
}

# ---- leave: read-only report ----
if ($Action -eq 'leave') {
    if (-not (Test-Command git)) { Stop-WithMessage 'Git is not installed.' }
    $folders = Get-RepoFolders
    if (-not $folders) { Stop-WithMessage "No repos found in $root" }
    $found = $false
    foreach ($folder in $folders) {
        $path = $folder.FullName
        # A worktree has a .git file; the main clone has a .git folder
        $isMain = Test-Path -LiteralPath (Join-Path $path '.git') -PathType Container
        $lines = @()
        $changes = @(git -C $path status --porcelain)
        if ($LASTEXITCODE -ne 0) { $lines += 'Git could not read this folder.' }
        if ($changes) { $lines += 'Uncommitted changes:'; $lines += $changes }
        $refs = @('HEAD')
        if ($isMain) { $refs += '--branches' }
        $commits = @(git -C $path log @refs --not --remotes --oneline)
        if ($commits) { $lines += 'Commits that are not pushed:'; $lines += $commits }
        if ($isMain) {
            $stashes = @(git -C $path stash list)
            if ($stashes) { $lines += 'Stashes (these never get pushed):'; $lines += $stashes }
        }
        if ($lines) {
            $found = $true
            Write-Host "`n$($folder.Name)" -ForegroundColor Yellow
            $lines | ForEach-Object { Write-Host "  $_" }
        } else { Write-Host "`n$($folder.Name): nothing left behind" -ForegroundColor Green }
    }
    if ($found) { Write-Host "`nCommit and push what you need. Already-merged branches can still be listed." -ForegroundColor Yellow; exit 1 }
    Write-Host "`nSafe to switch." -ForegroundColor Green
    exit 0
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Stop-WithMessage 'Use a normal PowerShell, not "Run as administrator": elevated agents cannot be reached from other tools.'
}
Update-SessionPath

# ---- tools ----
Write-Section 'Tools'
$missing = @($config.tools | Where-Object { $_ -and -not (Test-Command $_.command) })
if (-not $missing) { Write-Host '  all installed' }
foreach ($tool in $missing) {
    $source = if ($tool.winget) { "winget package $($tool.winget)" } else { "the script at $($tool.script)" }
    if (-not (Test-Apply "install $($tool.command) from $source")) { continue }
    if ($tool.winget) {
        # No auto-accept flags: you see and accept each license yourself
        winget install --id $tool.winget -e --source winget
    } elseif ($tool.script -match '^https://') {
        if ((Read-Host "  Download and run $($tool.script)? (y/n)") -ne 'y') { Add-Problem "$($tool.command): skipped."; continue }
        powershell -NoProfile -ExecutionPolicy Bypass -Command "irm '$($tool.script)' | iex"
    }
    Update-SessionPath
    if (-not (Test-Command $tool.command)) { Add-Problem "$($tool.command): still not found. Restart the computer or install it yourself, then run 'team' again." }
}
if (-not (Test-Command git)) {
    if (-not $dryRun) { Stop-WithMessage 'Git is required. Install it, then run "team" again.' }
}

# ---- sign-ins ----
if (Test-Command gh) {
    gh auth status *> $null
    if ($LASTEXITCODE -ne 0 -and (Test-Apply 'sign in to GitHub')) {
        gh auth login --hostname github.com --git-protocol https --web
        if ($config.githubScopes) { gh auth refresh -s (@($config.githubScopes) -join ',') }
    }
}
if (Test-Command git) {
    foreach ($key in 'user.name', 'user.email') {
        if (-not (git config --global $key) -and (Test-Apply "set git $key")) {
            $value = Read-Host "  Your git $key"
            if ($value) { git config --global $key $value }
        }
    }
}

# ---- repos and worktrees ----
Write-Section "Code in $root"
if (-not (Test-Path -LiteralPath $root) -and (Test-Apply "create $root")) { New-Item -ItemType Directory -Force $root | Out-Null }
foreach ($repo in @($config.repos | Where-Object { $_ })) {
    $path = Join-Path $root $repo.folder
    if (Test-Path -LiteralPath $path) { continue }
    if (-not (Test-Apply "clone $($repo.clone) into $($repo.folder)")) { continue }
    if ($repo.clone -match '^[\w.-]+/[\w.-]+$') { gh repo clone $repo.clone $path } else { git clone $repo.clone $path }
    if ($LASTEXITCODE -ne 0) { Add-Problem "$($repo.folder): clone failed." }
}
foreach ($tree in @($config.worktrees | Where-Object { $_ })) {
    $path = Join-Path $root $tree.folder
    if (Test-Path -LiteralPath $path) { continue }
    if (Test-Apply "create worktree $($tree.folder) from $($tree.repo)") {
        git -C (Join-Path $root $tree.repo) worktree add --detach $path
        if ($LASTEXITCODE -ne 0) { Add-Problem "$($tree.folder): worktree failed." }
    }
}
# Main clones first, so their fetch is done before the worktrees update
$folders = Get-RepoFolders | Sort-Object { -not (Test-Path -LiteralPath (Join-Path $_.FullName '.git') -PathType Container) }, Name
$managed = @(@($config.repos) + @($config.worktrees) | ForEach-Object { $_.folder })
foreach ($folder in @($folders | Where-Object { $managed -contains $_.Name })) {
    $path = $folder.FullName
    $name = $folder.Name
    if (-not (Test-Apply "update $name")) { continue }
    git -C $path fetch origin --quiet
    if ($LASTEXITCODE -ne 0) { Add-Problem "${name}: could not reach the remote."; continue }
    if (git -C $path status --porcelain) { Add-Problem "${name}: not updated, it has uncommitted changes."; continue }
    if (git -C $path branch --show-current) {
        # Fast-forward only: never merges or rebases
        git -C $path pull --ff-only --quiet
        if ($LASTEXITCODE -ne 0) { Add-Problem "${name}: could not update its branch." }
    } elseif (git -C $path log HEAD --not --remotes --oneline) {
        Add-Problem "${name}: not updated, it has commits that are not pushed."
    } else {
        git -C $path switch --detach origin/HEAD --quiet
        if ($LASTEXITCODE -ne 0) { Add-Problem "${name}: could not move to the latest default branch." }
    }
}

# ---- Docker ----
if ($config.docker -and (Test-Command docker)) {
    Write-Section 'Docker'
    docker info *> $null
    if ($LASTEXITCODE -eq 0) { Write-Host '  running' }
    elseif (Test-Apply 'start Docker Desktop') {
        $desktop = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
        if (Test-Path -LiteralPath $desktop) { Start-Process $desktop }
        for ($i = 0; $i -lt 60; $i++) { Start-Sleep -Seconds 3; docker info *> $null; if ($LASTEXITCODE -eq 0) { break } }
        if ($LASTEXITCODE -ne 0) { Add-Problem 'Docker is not responding. On a new machine run "wsl --install --no-distribution" as admin, restart, then run "team" again.' }
    }
}

# ---- local .NET secrets (existing values are kept; values are never printed) ----
foreach ($set in @($config.dotnetSecrets | Where-Object { $_ })) {
    $project = Join-Path $root $set.project
    if (-not (Test-Command dotnet) -or -not (Test-Path -LiteralPath $project)) { continue }
    $existing = @(dotnet user-secrets list --project $project)
    if ($LASTEXITCODE -ne 0) { Add-Problem "Secrets: could not read them for $($set.project)."; continue }
    foreach ($entry in $set.values.PSObject.Properties) {
        if ($existing | Where-Object { $_.StartsWith("$($entry.Name) = ") }) { continue }
        if (-not (Test-Apply "save the secret $($entry.Name)")) { continue }
        $value = [string]$entry.Value
        if ($value -eq '<random>') {
            $bytes = New-Object byte[] 48
            [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
            $value = [Convert]::ToBase64String($bytes)
        }
        dotnet user-secrets set $entry.Name $value --project $project | Out-Null
        if ($LASTEXITCODE -ne 0) { Add-Problem "Secrets: could not save $($entry.Name)." }
    }
}

# ---- your commands ----
$commands = @($config.run | Where-Object { $_ })
if ($commands) { Write-Section 'Commands' }
foreach ($item in $commands) {
    if (-not (Test-Apply "run in $($item.folder): $($item.command)")) { continue }
    $path = Join-Path $root $item.folder
    if (-not (Test-Path -LiteralPath $path)) { Add-Problem "$($item.folder): folder not found."; continue }
    Push-Location -LiteralPath $path
    $global:LASTEXITCODE = 0
    Invoke-Expression $item.command
    if ($LASTEXITCODE -ne 0) { Add-Problem "$($item.folder): '$($item.command)' failed." }
    Pop-Location
}

# ---- Claude Code plugins ----
if ($config.plugins -and (Test-Command claude)) {
    Write-Section 'Claude Code plugins'
    $installed = @(claude plugin list --json | Out-String | ConvertFrom-Json | ForEach-Object { $_ })
    $addedMarketplaces = $false
    foreach ($folderName in @($config.plugins.folders)) {
        $path = Join-Path $root $folderName
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $need = @($config.plugins.names | Where-Object { $plugin = $_; -not ($installed | Where-Object { $_.id -eq $plugin -and (-not $_.projectPath -or $_.projectPath.TrimEnd('\') -eq $path) }) })
        if (-not $need) { continue }
        if (-not (Test-Apply "install $($need -join ', ') in $folderName")) { continue }
        Push-Location -LiteralPath $path
        if (-not $addedMarketplaces) {
            foreach ($market in @($config.plugins.marketplaces)) { claude plugin marketplace add $market *> $null }
            $addedMarketplaces = $true
        }
        # Installing rewrites .claude/settings.json; put it back if it had no changes before
        $wasClean = -not (git status --porcelain -- .claude/settings.json)
        foreach ($plugin in $need) {
            claude plugin install $plugin --scope project
            if ($LASTEXITCODE -ne 0) { Add-Problem "${folderName}: could not install $plugin." }
        }
        if ($wasClean -and (git ls-files -- .claude/settings.json)) { git checkout --quiet -- .claude/settings.json }
        Pop-Location
    }
}

# ---- agents in herdr ----
$agents = @($config.agents | Where-Object { $_ })
function Get-Panes {
    $json = herdr pane list 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $json) { return $null }
    @(($json | ConvertFrom-Json).result.panes)
}
function Get-Agents { @((herdr agent list | ConvertFrom-Json).result.agents) }
# $false only when the pane's Claude process is visibly missing some of the configured arguments,
# which happens when herdr restores a session after a restart (it passes only --resume)
function Test-AgentSettings($paneId, $arguments) {
    $info = (herdr pane process-info --pane $paneId | ConvertFrom-Json).result.process_info
    $process = @($info.foreground_processes | Where-Object { $_.name -match '^claude' }) | Select-Object -First 1
    if (-not $process) { return $true }
    -not @($arguments | Where-Object { $process.argv -cnotcontains $_ })
}

if ($agents -and -not (Test-Command herdr)) {
    Write-Section 'Agents'
    Add-Problem 'herdr is not installed, so no agents were started.'
} elseif ($agents) {
    Write-Section 'Agents'
    $panes = Get-Panes
    if (-not $panes -and (Test-Apply 'open herdr in a new window')) {
        $quotedRoot = $root.Replace("'", "''")
        Start-Process powershell.exe -ArgumentList '-NoExit', '-Command', "`"Set-Location -LiteralPath '$quotedRoot'; herdr`""
        for ($i = 0; $i -lt 30 -and -not $panes; $i++) { Start-Sleep -Seconds 2; $panes = Get-Panes }
        if (-not $panes) { Add-Problem 'herdr did not start. Run "herdr" yourself, then run "team" again.' }
        # Give herdr time to restore earlier sessions before looking at them
        else { Start-Sleep -Seconds 15 }
    }
    $used = @()
    foreach ($agent in $agents) {
        $name = $agent.name
        $folder = Join-Path $root $agent.folder
        $arguments = @($agent.args | Where-Object { $_ })
        $running = if ($panes) { Get-Agents | Where-Object { $_.name -eq $name } | Select-Object -First 1 }
        $session = $null
        if ($running) {
            if (Test-AgentSettings $running.pane_id $arguments) { Write-Host "  $name is already running"; continue }
            if (@('idle', 'done') -notcontains $running.agent_status) {
                Add-Problem "${name}: running without its configured settings, but it is busy. Run 'team' again when it is idle."
                continue
            }
            if (-not (Test-Apply "restart $name with its configured settings, keeping its conversation")) { continue }
            $session = $running.agent_session.value
            herdr agent prompt $name '/exit' | Out-Null
            for ($i = 0; $i -lt 15; $i++) {
                Start-Sleep -Seconds 2
                if (-not (Get-Agents | Where-Object { $_.name -eq $name })) { break }
            }
            if (Get-Agents | Where-Object { $_.name -eq $name }) { Add-Problem "${name}: did not exit. Type /exit in its tab, then run 'team' again."; continue }
        } elseif (-not (Test-Apply "start $name in $($agent.folder)")) { continue }
        if (-not $panes) { continue }
        if (-not (Test-Path -LiteralPath $folder)) { Add-Problem "${name}: folder $($agent.folder) not found."; continue }
        $panes = Get-Panes
        $free = @($panes | Where-Object { -not $_.agent -and $used -notcontains $_.pane_id })
        # Each agent gets its own tab, named after it.
        # A restarted agent keeps its pane. Otherwise: a free pane already in the agent's folder,
        # then one in the root folder, else a new tab
        $pane = $null
        if ($running) { $pane = $panes | Where-Object { $_.pane_id -eq $running.pane_id } | Select-Object -First 1 }
        if (-not $pane) { $pane = $free | Where-Object { $_.cwd.TrimEnd('\') -eq $folder } | Select-Object -First 1 }
        if (-not $pane) { $pane = $free | Where-Object { $_.cwd.TrimEnd('\') -eq $root } | Select-Object -First 1 }
        if ($pane) {
            $id = $pane.pane_id
            if (@($panes | Where-Object { $_.tab_id -eq $pane.tab_id }).Count -gt 1) {
                herdr pane move $id --new-tab --label $name --no-focus | Out-Null
            } else {
                herdr tab rename $pane.tab_id $name | Out-Null
            }
        } else {
            $result = herdr tab create --workspace $panes[0].workspace_id --cwd $folder --label $name --no-focus
            $id = ($result | ConvertFrom-Json).result.root_pane.pane_id
            if (-not $id) { Add-Problem "${name}: could not create a tab."; continue }
            Start-Sleep -Seconds 3
        }
        $used += $id
        herdr pane run $id "Set-Location -LiteralPath '$($folder.Replace("'", "''"))'" | Out-Null
        if ($agent.env) {
            foreach ($variable in $agent.env.PSObject.Properties) {
                herdr pane run $id "`$env:$($variable.Name) = '$(([string]$variable.Value).Replace("'", "''"))'" | Out-Null
            }
        }
        Start-Sleep -Seconds 2
        # Resume only a conversation that was actually saved; an unused session has none
        if ($session -and (Test-Path (Join-Path $HOME ".claude\projects\*\$session.jsonl"))) {
            $arguments = @('--resume', $session) + $arguments
        }
        $reply = herdr agent start $name --kind claude --pane $id --timeout 90000 -- @arguments
        if ("$reply" -notmatch 'agent_started') { Add-Problem "${name}: did not start. Look at its pane; it may be asking you to sign in or trust the folder." }
    }
}

Write-Host ''
if ($problems.Count) {
    Write-Host 'Needs your attention:' -ForegroundColor Yellow
    $problems | ForEach-Object { Write-Host "  $_" }
    exit 1
}
if ($dryRun) { Write-Host 'Check finished. Nothing was changed.' -ForegroundColor Green }
else { Write-Host 'Ready to work.' -ForegroundColor Green }
exit 0
