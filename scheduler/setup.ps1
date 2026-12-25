# Guided setup for the 5-minute trigger. Safe to run again at any time.
# The GitHub token is pasted straight into Cloudflare's tool; it is never saved here.
Set-Location $PSScriptRoot
$wrangler = 'wrangler@4'
function Stop-Setup($why) { Write-Host "`n$why" -ForegroundColor Red; Read-Host 'Press Enter to close'; exit 1 }

Write-Host "`nSTEP 1 of 3: Cloudflare account" -ForegroundColor Cyan
Write-Host 'A sign-up page is opening. Create a free account, or sign in, and verify your email.'
Write-Host 'You do not need a paid plan, a card or a domain.'
Start-Process 'https://dash.cloudflare.com/sign-up'
Read-Host 'Press Enter here once you are signed in to Cloudflare'
Write-Host 'Now approve the request that opens in your browser (within 2 minutes).'
npx.cmd --yes $wrangler login --scopes account:read user:read workers_scripts:write
if ($LASTEXITCODE -ne 0) { Stop-Setup 'Cloudflare sign-in did not finish. Run this script again.' }

Write-Host "`nSTEP 2 of 3: install the trigger" -ForegroundColor Cyan
Write-Host 'The Workers page is opening. Cloudflare needs you to visit it once before timers work.'
Start-Process 'https://dash.cloudflare.com/?to=/:account/workers-and-pages'
Read-Host 'Press Enter here once that page has loaded'
npx.cmd --yes $wrangler deploy
if ($LASTEXITCODE -ne 0) { Stop-Setup 'The install failed. The message above says why.' }

Write-Host "`nSTEP 3 of 3: let it start your GitHub builds" -ForegroundColor Cyan
Write-Host 'A GitHub page is opening. On it:'
Write-Host '  1. Repository access: choose "Only select repositories", then nearby'
Write-Host '  2. Permissions: check that Actions is "Read and write" (add it if missing)'
Write-Host '  3. Click Generate token and copy it'
Start-Process 'https://github.com/settings/personal-access-tokens/new?name=nearby-scheduler&description=Starts+the+nearby+event+build&target_name=learnerkang&expires_in=365&actions=write'
Write-Host 'Paste it below. Nothing readable will show as you paste. Do not share it anywhere else.' -ForegroundColor Yellow
npx.cmd --yes $wrangler secret put GITHUB_TOKEN
if ($LASTEXITCODE -ne 0) { Stop-Setup 'The token was not saved. Run this script again.' }

Write-Host "`nDone. The first automatic build should start within about 5 minutes." -ForegroundColor Green
Read-Host 'Press Enter to close'
