# Connects Nixee on the photo frame to Google Photos (Picker API).
#
# Google doesn't allow Photos sign-in on a TV-style device, so the sign-in
# happens once in this computer's browser. The resulting connection is sent
# to the frame, which then refreshes its own access from then on.
#
# Before running:
#   - On the frame: Nixee -> Settings -> Google Photos (it shows "Waiting for setup").
#   - Environment: GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET from your
#     Google Cloud "Desktop app" OAuth client.
#
# Usage: pwsh -File connect-google.ps1 -Frame 192.168.1.50

param(
    [Parameter(Mandatory)][string]$Frame, # shown on the frame
    [int]$FramePort = 8766,
    [int]$TimeoutSeconds = 300
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Web
$clientId = $env:GOOGLE_CLIENT_ID
$clientSecret = $env:GOOGLE_CLIENT_SECRET
# Not in the environment: ask (the secret is typed hidden).
if (-not $clientId) { $clientId = Read-Host 'Paste the Client ID (Desktop app)' }
if (-not $clientSecret) {
    $sec = Read-Host 'Paste the Client secret' -AsSecureString
    $clientSecret = [System.Net.NetworkCredential]::new('', $sec).Password
}
if (-not $clientId -or -not $clientSecret) { throw 'Both the Client ID and the Client secret are needed.' }
$clientId = $clientId.Trim(); $clientSecret = $clientSecret.Trim()

# 1. Is the frame waiting?
try {
    $status = Invoke-RestMethod "http://${Frame}:$FramePort/google" -TimeoutSec 5
} catch {
    throw "The frame isn't waiting for setup. On the frame open Nixee -> Settings -> Google Photos, then run this again."
}
Write-Host "Frame found at ${Frame}."

# 2. Sign in in the browser (loopback redirect + PKCE).
$listener = [System.Net.HttpListener]::new()
$port = Get-Random -Minimum 49152 -Maximum 65000
$redirect = "http://127.0.0.1:$port/"
$listener.Prefixes.Add($redirect)
$listener.Start()

$bytes = [byte[]]::new(32); [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
$verifier = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
$challenge = [Convert]::ToBase64String([System.Security.Cryptography.SHA256]::HashData([Text.Encoding]::ASCII.GetBytes($verifier))).TrimEnd('=').Replace('+', '-').Replace('/', '_')
$state = [guid]::NewGuid().ToString('N')
$scope = 'https://www.googleapis.com/auth/photospicker.mediaitems.readonly'

$auth = 'https://accounts.google.com/o/oauth2/v2/auth?' + (@(
    "client_id=$([uri]::EscapeDataString($clientId))",
    "redirect_uri=$([uri]::EscapeDataString($redirect))",
    'response_type=code',
    "scope=$([uri]::EscapeDataString($scope))",
    'access_type=offline',
    'prompt=consent',
    "state=$state",
    "code_challenge=$challenge",
    'code_challenge_method=S256'
) -join '&')

Write-Host 'Opening Google sign-in in your browser...'
Start-Process $auth

$pending = $listener.GetContextAsync()
if (-not $pending.Wait([TimeSpan]::FromSeconds($TimeoutSeconds))) {
    $listener.Stop(); throw 'Timed out waiting for the Google sign-in.'
}
$ctx = $pending.Result
$q = [System.Web.HttpUtility]::ParseQueryString($ctx.Request.Url.Query)
$ok = $q['code'] -and $q['state'] -eq $state
$html = if ($ok) { '<h2 style="font-family:sans-serif">Signed in. Finishing on the frame &ndash; you can close this tab.</h2>' } else { "<h2 style=""font-family:sans-serif"">Sign-in failed: $($q['error'])</h2>" }
$buf = [Text.Encoding]::UTF8.GetBytes($html)
$ctx.Response.ContentType = 'text/html; charset=utf-8'
$ctx.Response.OutputStream.Write($buf, 0, $buf.Length)
$ctx.Response.Close()
$listener.Stop()
if (-not $ok) { throw "Google sign-in failed: $($q['error'])" }

# 3. Exchange the code for a long-lived refresh token.
$token = Invoke-RestMethod 'https://oauth2.googleapis.com/token' -Method Post -Body @{
    code          = $q['code']
    client_id     = $clientId
    client_secret = $clientSecret
    redirect_uri  = $redirect
    grant_type    = 'authorization_code'
    code_verifier = $verifier
}
if (-not $token.refresh_token) { throw 'Google did not return a refresh token. Remove Nixee from https://myaccount.google.com/permissions and run this again.' }

# 4. Hand it to the frame (it checks it works before saving).
$body = @{ clientId = $clientId; clientSecret = $clientSecret; refreshToken = $token.refresh_token } | ConvertTo-Json
$r = Invoke-RestMethod "http://${Frame}:$FramePort/google" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 60
if ($r.ok) { Write-Host 'Done: Google Photos is connected on the frame.' } else { throw "The frame rejected the connection: $($r.error)" }
