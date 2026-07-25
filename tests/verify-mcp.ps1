[CmdletBinding()]
param(
    [string]$McpEndpoint = "http://127.0.0.1:8080/mcp",
    [string]$ManagementEndpoint = "http://127.0.0.1:9991",
    [int]$ExpectedToolCount = 0,
    [string[]]$RequiredTools = @(),
    [string[]]$ForbiddenTools = @(),
    [switch]$ListTools,
    [switch]$CompareApplications,
    [string]$IqUrl = $env:SONATYPE_IQ_URL,
    [string]$IqUsername = $env:SONATYPE_IQ_USERNAME,
    [string]$IqPassword = $env:SONATYPE_IQ_PASSWORD
)

$ErrorActionPreference = "Stop"

function ConvertTo-McpJson {
    param([Parameter(Mandatory = $true)]$Value)
    return $Value | ConvertTo-Json -Depth 20 -Compress
}

function Expand-ToolList {
    param([string[]]$Values)

    return @(
        $Values |
            ForEach-Object { $_ -split "," } |
            ForEach-Object { $_.Trim() } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
            Select-Object -Unique
    )
}

function Invoke-McpPost {
    param(
        [Parameter(Mandatory = $true)][string]$SessionId,
        [Parameter(Mandatory = $true)]$Payload
    )
    return Invoke-RestMethod `
        -Method Post `
        -Uri $McpEndpoint `
        -Headers @{"Mcp-Session-Id" = $SessionId} `
        -ContentType "application/json" `
        -Body (ConvertTo-McpJson $Payload)
}

Write-Host "[1/4] Checking management health..."
$health = Invoke-RestMethod -Uri "$($ManagementEndpoint.TrimEnd('/'))/health"
if ($health -ne "ok") {
    throw "Health endpoint returned '$health', expected 'ok'."
}

Write-Host "[2/4] Initializing MCP session..."
$initialize = @{
    jsonrpc = "2.0"
    id      = 0
    method  = "initialize"
    params  = @{
        protocolVersion = "2024-11-05"
        capabilities    = @{}
        clientInfo      = @{
            name    = "sonatypeiq-mcp-verifier"
            version = "1.0"
        }
    }
}
$initResponse = Invoke-WebRequest `
    -UseBasicParsing `
    -Method Post `
    -Uri $McpEndpoint `
    -ContentType "application/json" `
    -Body (ConvertTo-McpJson $initialize)
$sessionId = $initResponse.Headers["Mcp-Session-Id"]
if ([string]::IsNullOrWhiteSpace($sessionId)) {
    throw "MCP server did not return Mcp-Session-Id."
}

$null = Invoke-McpPost -SessionId $sessionId -Payload @{
    jsonrpc = "2.0"
    method  = "notifications/initialized"
    params  = @{}
}

Write-Host "[3/4] Validating exposed tools..."
$toolResponse = Invoke-McpPost -SessionId $sessionId -Payload @{
    jsonrpc = "2.0"
    id      = 1
    method  = "tools/list"
    params  = @{}
}
$toolNames = @($toolResponse.result.tools | ForEach-Object { $_.name } | Sort-Object)
$requiredToolNames = Expand-ToolList -Values $RequiredTools
$forbiddenToolNames = Expand-ToolList -Values $ForbiddenTools

if ($ExpectedToolCount -gt 0 -and $toolNames.Count -ne $ExpectedToolCount) {
    throw "Expected $ExpectedToolCount tools, got $($toolNames.Count)."
}
foreach ($name in $requiredToolNames) {
    if (-not [string]::IsNullOrWhiteSpace($name) -and $name -notin $toolNames) {
        throw "Required tool '$name' is not exposed."
    }
}
foreach ($name in $forbiddenToolNames) {
    if (-not [string]::IsNullOrWhiteSpace($name) -and $name -in $toolNames) {
        throw "Forbidden tool '$name' is exposed."
    }
}
Write-Host "      Exposed tools: $($toolNames.Count)"
if ($ListTools) {
    $toolNames | ForEach-Object { Write-Host "      - $_" }
}

if ($CompareApplications) {
    Write-Host "[4/4] Comparing GetApplications with the native IQ REST API..."
    if ([string]::IsNullOrWhiteSpace($IqUrl) -or
        [string]::IsNullOrWhiteSpace($IqUsername) -or
        [string]::IsNullOrWhiteSpace($IqPassword)) {
        throw "CompareApplications requires IqUrl, IqUsername, and IqPassword."
    }
    if ("GetApplications" -notin $toolNames) {
        throw "GetApplications must be exposed for live comparison."
    }

    $mcpResponse = Invoke-McpPost -SessionId $sessionId -Payload @{
        jsonrpc = "2.0"
        id      = 2
        method  = "tools/call"
        params  = @{
            name      = "GetApplications"
            arguments = @{includeCategories = $true}
        }
    }
    if ($mcpResponse.result.isError) {
        throw "GetApplications returned an MCP error: $($mcpResponse.result.content[0].text)"
    }
    $mcpPayload = $mcpResponse.result.content[0].text | ConvertFrom-Json

    $credentialBytes = [Text.Encoding]::UTF8.GetBytes("${IqUsername}:${IqPassword}")
    $basicCredential = [Convert]::ToBase64String($credentialBytes)
    $directPayload = Invoke-RestMethod `
        -Uri "$($IqUrl.TrimEnd('/'))/api/v2/applications?includeCategories=true" `
        -Headers @{Authorization = "Basic $basicCredential"}

    $mcpNormalized = @($mcpPayload.applications | Sort-Object id) |
        ConvertTo-Json -Depth 20 -Compress
    $directNormalized = @($directPayload.applications | Sort-Object id) |
        ConvertTo-Json -Depth 20 -Compress
    if ($mcpNormalized -ne $directNormalized) {
        throw "MCP GetApplications response differs from direct IQ REST response."
    }
}
else {
    Write-Host "[4/4] Live IQ comparison skipped (use -CompareApplications to enable)."
}

Write-Host "PASS: MCP health, protocol, and tool exposure checks succeeded." -ForegroundColor Green
