#requires -Version 7.0
# Send the latest uploaded tester APK to the current Firebase tester roster.
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [int]$BuildNumber,
    [securestring]$AccessToken
)

$ErrorActionPreference = 'Stop'
if (-not $AccessToken) {
    $token = gcloud auth print-access-token
    if ($LASTEXITCODE -ne 0 -or -not $token) { throw 'Sign in with gcloud auth login first.' }
    $AccessToken = ConvertTo-SecureString $token -AsPlainText -Force
}
$auth = @{ Authentication = 'Bearer'; Token = $AccessToken }
$config = Get-Content -Raw (Join-Path $PSScriptRoot '../android/app/google-services.json') | ConvertFrom-Json
$client = $config.client | Where-Object { $_.client_info.android_client_info.package_name -eq 'com.schwatech.monohub.dev' }
$project = "https://firebaseappdistribution.googleapis.com/v1/projects/$($config.project_info.project_number)"
$app = "$project/apps/$($client.client_info.mobilesdk_app_id)"
$release = (Invoke-RestMethod @auth -Uri "$app/releases?pageSize=1").releases[0]
if ($release.binaryType -ne 'APK' -or $release.buildVersion -ne "$BuildNumber") {
    throw "Expected APK build $BuildNumber. The latest upload is $($release.binaryType) build $($release.buildVersion)."
}

$emails = @(
    $uri = "$project/testers?pageSize=100"
    do {
        $page = Invoke-RestMethod @auth -Uri $uri
        foreach ($tester in $page.testers) {
            [Uri]::UnescapeDataString($tester.name.Split('/')[-1])
        }
        $uri = "$project/testers?pageSize=100&pageToken=$([Uri]::EscapeDataString([string]$page.nextPageToken))"
    } while ($page.nextPageToken)
)
if (!$emails.Count) { throw 'No Firebase testers found.' }
if ($PSCmdlet.ShouldProcess("$($emails.Count) Firebase testers", "Distribute Android build $BuildNumber")) {
    $endpoint = "https://firebaseappdistribution.googleapis.com/v1/$($release.name):distribute"
    # Firebase allows at most 999 recipients per request.
    for ($i = 0; $i -lt $emails.Count; $i += 999) {
        $last = [Math]::Min($i + 998, $emails.Count - 1)
        $body = @{ testerEmails = $emails[$i..$last] } | ConvertTo-Json -Compress
        Invoke-RestMethod @auth -Method Post -Uri $endpoint -ContentType 'application/json' -Body $body | Out-Null
    }
    Write-Output "Distributed build $BuildNumber to $($emails.Count) testers. $($release.testingUri)"
}
