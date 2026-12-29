# RunFSCMPipeline LCS API URI parameterization tests under StrictMode 2.0

function Invoke-RunFSCMPipelineLcsUriScenario {
    param(
        [string]$LcsApiUri = '',
        [string]$SettingsLcsApiUri = ''
    )

    $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("fscps-runpipeline-test-" + [guid]::NewGuid().ToString('N'))
    $actionDir = Join-Path $tempRoot 'RunPipeline'
    $workspaceDir = Join-Path $tempRoot 'workspace'
    $artifactsDir = Join-Path $tempRoot 'artifacts'
    $metaDir = Join-Path $tempRoot 'Metadata'
    New-Item -ItemType Directory -Path $actionDir, $workspaceDir, $artifactsDir, $metaDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $artifactsDir 'pkg.zip') -Value 'pkg'

    try {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'RunPipeline.ps1') -Destination (Join-Path $actionDir 'RunPipeline.ps1') -Force
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'RunFSCMPipeline.ps1') -Destination (Join-Path $actionDir 'RunFSCMPipeline.ps1') -Force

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

function OutputInfo { param([string]$Message) }
function OutputError { param([string]$message) throw $message }
function installModules { param([string[]]$modules) }
function Convert-FSCPSTextToAscii { param($Text, $Font, $BorderType, $HorizontalLayout, $ScreenWigth, $Padding) }
function Get-ActionContext { [pscustomobject]@{ Payload = [pscustomobject]@{ inputs = [pscustomobject]@{ versionNumber = '' } } } }
function Get-FSCPSSettings {
    param([string]$SettingsJsonString, [switch]$OutputAsHashtable)
    return ($SettingsJsonString | ConvertFrom-Json | ConvertTo-HashTable)
}
function Get-VersionData { param([string]$sdkVersion) [pscustomobject]@{ AppVersion = '10.0'; PlatformVersion = '7.0' } }
function Get-FSCModels { param([string]$metadataPath, [switch]$includeTest, [switch]$all) return 'DemoModel' }
function Invoke-FSCPSCompile {
    param([string]$SourcesPath, [switch]$Force)
    return [pscustomobject]@{
        PACKAGE_NAME   = 'DemoPkg'
        PACKAGE_PATH   = Join-Path $global:RunPipelineTestArtifactsDir 'pkg.zip'
        ARTIFACTS_PATH = $global:RunPipelineTestArtifactsDir
    }
}
function Get-D365LcsApiToken {
    [CmdletBinding()]
    param([string]$ClientId, [string]$Username, [string]$Password, [string]$LcsApiUri)
    $global:RunPipelineCapturedLcsApiUri = $LcsApiUri
    return [pscustomobject]@{ AccessToken = 'token'; LcsApiUri = $LcsApiUri }
}
function Set-D365LcsApiConfig {
    [CmdletBinding()]
    param([Parameter(ValueFromPipeline)]$Token, [string]$ProjectId)
}
function Invoke-D365LcsUpload {
    [CmdletBinding()]
    param([string]$FilePath, [string]$FileType, [string]$Name, [switch]$EnableException)
    return [pscustomobject]@{ AssetId = '00000000-0000-0000-0000-000000000001' }
}
'@
        [System.IO.File]::WriteAllText((Join-Path $tempRoot 'FSC-PS-Helper.ps1'), $mockHelper, (New-Object System.Text.UTF8Encoding($false)))

        $global:RunPipelineTestArtifactsDir = $artifactsDir
        $global:RunPipelineCapturedLcsApiUri = $null

        $ghOut = Join-Path $tempRoot 'gh_out.txt'
        $ghEnv = Join-Path $tempRoot 'gh_env.txt'
        New-Item -ItemType File -Path $ghOut, $ghEnv -Force | Out-Null

        $oldWorkspace = $env:GITHUB_WORKSPACE
        $oldWorkflow = $env:GITHUB_WORKFLOW
        $oldOut = $env:GITHUB_OUTPUT
        $oldEnv = $env:GITHUB_ENV
        try {
            $env:GITHUB_WORKSPACE = $workspaceDir
            $env:GITHUB_WORKFLOW = 'CI'
            $env:GITHUB_OUTPUT = $ghOut
            $env:GITHUB_ENV = $ghEnv

            $settingsObj = @{
                secretsList          = @('repoTokenSecretName', 'lcsUsernameSecretname', 'lcsPasswordSecretName')
                repoTokenSecretName  = 'GH_PAT'
                lcsUsernameSecretname = 'LCS_USER'
                lcsPasswordSecretName = 'LCS_PASS'
                buildVersion         = '10.0.38'
                sourceBranch         = ''
                currentBranch        = 'main'
                buildPath            = 'Build'
                metadataPath         = $metaDir
                specifyModelsManually = 'false'
                includeTestModel     = 'false'
                generatePackages     = $true
                uploadPackageToLCS   = $true
                deploy               = $false
                lcsClientId          = 'client-id'
                lcsProjectId         = '12345'
            }
            if (-not [string]::IsNullOrWhiteSpace($SettingsLcsApiUri)) {
                $settingsObj['lcsApiUri'] = $SettingsLcsApiUri
            }
            $settingsJson = $settingsObj | ConvertTo-Json -Compress
            $secretsJson = '{"GH_PAT":"pat","LCS_USER":"u","LCS_PASS":"p"}'

            & (Join-Path $actionDir 'RunPipeline.ps1') `
                -actor 'octocat' `
                -token 'pat' `
                -DynamicsVersion '10.0.38' `
                -EnvironmentName 'UAT' `
                -settingsJson $settingsJson `
                -secretsJson $secretsJson `
                -type 'FSCM' `
                -LcsApiUri $LcsApiUri | Out-Null

            return $global:RunPipelineCapturedLcsApiUri
        }
        finally {
            $env:GITHUB_WORKSPACE = $oldWorkspace
            $env:GITHUB_WORKFLOW = $oldWorkflow
            $env:GITHUB_OUTPUT = $oldOut
            $env:GITHUB_ENV = $oldEnv
            Remove-Variable -Name RunPipelineTestArtifactsDir, RunPipelineCapturedLcsApiUri -Scope Global -ErrorAction SilentlyContinue
        }
    }
    finally {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if (Get-Module -Name Pester -ErrorAction SilentlyContinue) {
    Describe 'RunFSCMPipeline LCS API URI parameterization' {
        It 'defaults to https://lcsapi.lcs.dynamics.com when no override is supplied' {
            (Invoke-RunFSCMPipelineLcsUriScenario) | Should -Be 'https://lcsapi.lcs.dynamics.com'
        }

        It 'uses an explicit regional LCS API URI parameter' {
            (Invoke-RunFSCMPipelineLcsUriScenario -LcsApiUri 'https://lcsapi.eu.lcs.dynamics.com') | Should -Be 'https://lcsapi.eu.lcs.dynamics.com'
        }

        It 'normalizes a bare hostname parameter to https://' {
            (Invoke-RunFSCMPipelineLcsUriScenario -LcsApiUri 'lcsapi.eu.lcs.dynamics.com/') | Should -Be 'https://lcsapi.eu.lcs.dynamics.com'
        }

        It 'falls back to settingsJson.lcsApiUri when parameter is omitted' {
            (Invoke-RunFSCMPipelineLcsUriScenario -SettingsLcsApiUri 'lcsapi.fr.lcs.dynamics.com') | Should -Be 'https://lcsapi.fr.lcs.dynamics.com'
        }
    }
}
