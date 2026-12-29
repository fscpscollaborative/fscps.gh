# PublishRelease regression tests (no prior release vs existing prior release under StrictMode 2.0)

function Invoke-PublishReleaseScenario {
    param(
        $LatestReleaseMockResult
    )

    $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("fscps-publishrelease-test-" + [guid]::NewGuid().ToString('N'))
    $actionDir = Join-Path $tempRoot 'PublishRelease'
    $artifactsDir = Join-Path $tempRoot 'artifacts'
    $workspaceDir = Join-Path $tempRoot 'workspace'
    New-Item -ItemType Directory -Path $actionDir, $artifactsDir, $workspaceDir -Force | Out-Null

    try {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'PublishRelease.ps1') -Destination (Join-Path $actionDir 'PublishRelease.ps1') -Force

        $stateFile = Join-Path $tempRoot 'captured.json'
        $mockHelper = @'
$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2.0

function ConvertTo-HashTable {
    [CmdletBinding()]
    param([Parameter(ValueFromPipeline)][PSCustomObject] $object)
    $ht = @{}
    if ($object) { $object.PSObject.Properties | ForEach-Object { $ht[$_.Name] = $_.Value } }
    $ht
}

function ConvertTo-OrderedDictionary {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true, ValueFromPipeline = $true)][hashtable] $InputObject)
    process {
        $od = New-Object "System.Collections.Specialized.OrderedDictionary"
        foreach ($entry in $InputObject.GetEnumerator()) { $od.Add([string]$entry.Key, $entry.Value) }
        Write-Output $od
    }
}

function OutputInfo { param([string]$Message) }
function OutputError { param([string]$message) throw $message }

function Get-ActionContext {
    [pscustomobject]@{
        Payload = [pscustomobject]@{
            inputs = [pscustomobject]@{
                name          = 'My-Release'
                versionNumber = '1.0.0'
            }
            repository = [pscustomobject]@{
                name = 'demo-repo'
            }
        }
    }
}

function Get-LatestRelease {
    param([string]$token)
    return $global:PublishReleaseTestLatestRelease
}

function Get-ReleaseNotes {
    param([string]$token, [string]$tag_name, [string]$previous_tag_name)
    $global:PublishReleaseTestCapturedNotes = @{
        tag_name          = $tag_name
        previous_tag_name = $previous_tag_name
    }
    return [pscustomobject]@{ Content = '{"body":"Generated notes"}' }
}

function Publish-GithubRelease {
    [CmdletBinding()]
    param(
        [string]$AccessToken,
        [string]$RepositoryOwner,
        [string]$RepositoryName,
        [string]$TagName,
        [string]$Name,
        [string]$Title,
        [string]$ReleaseText,
        [switch]$Draft,
        [switch]$PreRelease,
        [string[]]$Artifact
    )
    $global:PublishReleaseTestCapturedPublish = @{
        TagName     = $TagName
        ReleaseText = $ReleaseText
    }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $tempRoot 'FSC-PS-Helper.ps1'), $mockHelper, (New-Object System.Text.UTF8Encoding($false)))

        $global:PublishReleaseTestLatestRelease = $LatestReleaseMockResult
        $global:PublishReleaseTestCapturedNotes = $null
        $global:PublishReleaseTestCapturedPublish = $null

        $oldWorkspace = $env:GITHUB_WORKSPACE
        $oldOwner = $env:GITHUB_REPOSITORY_OWNER
        try {
            $env:GITHUB_WORKSPACE = $workspaceDir
            $env:GITHUB_REPOSITORY_OWNER = 'demo-owner'

            $settingsJson = '{"secretsList":["repoTokenSecretName"],"repoTokenSecretName":"GH_PAT","sourceBranch":"","currentBranch":"main"}'
            $secretsJson = '{"GH_PAT":"dummy-token"}'

            & (Join-Path $actionDir 'PublishRelease.ps1') `
                -actor 'octocat' `
                -token 'dummy-token' `
                -settingsJson $settingsJson `
                -secretsJson $secretsJson `
                -artifactsPath $artifactsDir `
                -type 'FSCM' | Out-Null

            return [pscustomobject]@{
                Notes   = $global:PublishReleaseTestCapturedNotes
                Publish = $global:PublishReleaseTestCapturedPublish
            }
        }
        finally {
            $env:GITHUB_WORKSPACE = $oldWorkspace
            $env:GITHUB_REPOSITORY_OWNER = $oldOwner
            Remove-Variable -Name PublishReleaseTestLatestRelease, PublishReleaseTestCapturedNotes, PublishReleaseTestCapturedPublish -Scope Global -ErrorAction SilentlyContinue
        }
    }
    finally {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if (Get-Module -Name Pester -ErrorAction SilentlyContinue) {
    Describe 'PublishRelease.ps1' {
        It 'succeeds with empty previous_tag_name when no prior release exists' {
            $result = Invoke-PublishReleaseScenario -LatestReleaseMockResult $null
            $result.Notes.tag_name | Should -Be 'v1.0.0_main'
            $result.Notes.previous_tag_name | Should -Be ''
            $result.Publish.TagName | Should -Be 'v1.0.0_main'
            $result.Publish.ReleaseText | Should -Be 'Generated notes'
        }

        It 'passes previous_tag_name when a prior release exists' {
            $prior = [pscustomobject]@{ tag_name = 'v0.9.0_main' }
            $result = Invoke-PublishReleaseScenario -LatestReleaseMockResult $prior
            $result.Notes.previous_tag_name | Should -Be 'v0.9.0_main'
            $result.Publish.ReleaseText | Should -Be 'Generated notes'
        }
    }
}
