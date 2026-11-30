# ==============================================================================
# live-trace.ps1
# 1-Terminal Live Architecture Trace Monitor (Windows PowerShell 5.1 & 7+)
#
# Preserves 100% original Docker images (Eclipse BaSyx, Keycloak, Leo STS,
# Company Lookup), hides all raw/noisy logs (healthchecks, keepalives,
# stacktraces, Base64 strings) and explicitly prints [SENDER -> EMPFAENGER]
# for every architectural step in a single uniform format.
# ==============================================================================
param(
    [string]$Namespace = "dataspace"
)

function Decode-Base64Url([string]$raw) {
    if ([string]::IsNullOrWhiteSpace($raw)) { return $raw }
    try {
        $s = $raw.Trim().Replace('-', '+').Replace('_', '/')
        $pad = (4 - ($s.Length % 4)) % 4
        if ($pad -gt 0 -and $pad -lt 4) { $s = $s + ("=" * $pad) }
        $bytes = [Convert]::FromBase64String($s)
        return [System.Text.Encoding]::UTF8.GetString($bytes)
    } catch {
        return $raw
    }
}

function Write-Trace([string]$step, [string]$route, [string]$msg, [string]$color = "White") {
    $ts = (Get-Date).ToString("HH:mm:ss")
    $line = ("[{0}] | {1,-16} | {2,-35} | {3}" -f $ts, $step, $route, $msg)
    Write-Host $line -ForegroundColor $color
}

Write-Host "==============================================================================================================" -ForegroundColor Cyan
Write-Host "  6-ACTOR DATASPACE - LIVE ARCHITECTURE TRACE MONITOR (1-Terminal Ansicht: WER -> WEN)" -ForegroundColor Cyan
Write-Host "  Format: [ZEIT] | [SCHRITT]        | [SENDER -> EMPFAENGER]              | [AKTION / DETAILS]" -ForegroundColor Gray
Write-Host "==============================================================================================================" -ForegroundColor Cyan
Write-Host ""

$script:LastCaller = "Aufrufer"
$selector = "app in (company-lookup, keycloak, actor-a-gateway, actor-b-gateway, actor-c-gateway, actor-d-gateway, actor-e-gateway, actor-f-gateway, actor-d-secsm, actor-e-secsm, actor-a-aas, actor-b-aas, actor-c-aas, actor-d-aas, actor-e-aas, actor-f-aas)"

kubectl logs -f --tail=0 --prefix=true --max-log-requests=35 -n $Namespace -l $selector 2>$null | ForEach-Object {
    $line = $_
    if ([string]::IsNullOrWhiteSpace($line)) { return }

    # 1. Company Lookup Discovery (Caller -> company-lookup -> PostgreSQL)
    if ($line -match "company-lookup" -and $line -match "GET /api/v2/companies") {
        if ($line -match "asset_id=([^&\s`"]+)") {
            $urn = Decode-Base64Url $Matches[1]
            $status = "200"
            if ($line -match "HTTP/1\.[01]`"\s+(\d+)") { $status = $Matches[1] }
            Write-Host "--------------------------------------------------------------------------------------------------------------" -ForegroundColor DarkGray
            Write-Trace "1. DISCOVERY" "Aufrufer -> company-lookup (DB)" "GET /companies?asset_id -> URN [$urn] (HTTP $status)" "Cyan"
        }
        return
    }

    # 2. Keycloak Identity Provider Token Issuance (Caller -> keycloak)
    if ($line -match "keycloak" -and $line -match "CLIENT_LOGIN") {
        $realm  = "unbekannt"
        $client = "unbekannt"
        if ($line -match "realmId=`"?([^`",\s]+)`"?")  { $realm  = $Matches[1] }
        if ($line -match "clientId=`"?([^`",\s]+)`"?") { $client = $Matches[1] }
        if ($realm -ne "BaSyx" -and $client -ne "workstation-1") {
            $script:LastCaller = $realm
            Write-Trace "2. KEYCLOAK-IDP" "$realm -> keycloak ($realm)" "POST /token (client_id=$client) -> Quell-JWT ausgestellt" "Blue"
        }
        return
    }

    # 3, 4a, 4b, 7. Structured Gateway & STS Trace
    if ($line -match "\[ARCH-TRACE\]\|(.+)$") {
        $payload = $Matches[1]
        $parts = $payload -split "\|"
        $kind  = if ($parts.Length -gt 0) { $parts[0] } else { "" }
        $actor = if ($parts.Length -gt 1) { $parts[1] } else { "" }
        $kv = @{}
        for ($i = 2; $i -lt $parts.Length; $i++) {
            if ($parts[$i] -match "^([^=]+)=(.*)$") {
                $kv[$Matches[1]] = $Matches[2]
            } else {
                $kv["REQ"] = $parts[$i]
            }
        }

        if ($kind -eq "GATEWAY_IN") {
            $urn   = $kv["URN"]
            $iss   = $kv["ISS"]
            $roles = $kv["ROLES"]
            $caller = if ($iss -match "keycloak-realm/(.+)$") { $Matches[1] } else { $script:LastCaller }
            $script:LastCaller = $caller
            Write-Trace "3. GATEWAY-IN" "$caller -> $actor-gateway" "Request fuer [$urn] mit Quell-JWT (Rollen=[$roles])" "Yellow"
        } elseif ($kind -eq "STS_EXCHANGE") {
            $srcIss = $kv["SRC_ISS"]
            $dstAud = $kv["DST_AUD"]
            $roles  = $kv["ROLES"]
            Write-Trace "4a. TOKEN-STS" "$actor-gateway -> $actor-sts" "POST /sts/token (RFC 8693): Pruefe [$srcIss] via Keycloak JWKS" "Magenta"
            Write-Trace "4b. PROXY-AAS" "$actor-gateway -> $actor-aas" "Leite Request weiter mit neuem STS-Ziel-JWT (aud=$dstAud, Rollen=[$roles])" "Magenta"
        } elseif ($kind -eq "GATEWAY_OUT") {
            $status = $kv["STATUS"]
            $urn    = $kv["URN"]
            if ($status -match "^2") {
                Write-Trace "7. HTTP-RESULT" "$actor-gateway -> $($script:LastCaller)" "HTTP $status (ZUGRIFF ERLAUBT) fuer [$urn]" "Green"
            } elseif ($status -eq "401" -or $status -eq "403") {
                Write-Trace "7. HTTP-RESULT" "$actor-gateway -> $($script:LastCaller)" "HTTP $status (ZUGRIFF VERWEIGERT) fuer [$urn]" "Red"
            } else {
                Write-Trace "7. HTTP-RESULT" "$actor-gateway -> $($script:LastCaller)" "HTTP $status fuer [$urn]" "White"
            }
        }
        return
    }

    # 5. BaSyx Security Submodel (actor-x-aas -> actor-x-secsm -> MongoDB)
    if ($line -match "-secsm-" -and $line -match "SubmodelTargetPermissionVerifier" -and $line -match "requested:\s*\[([^\]]+)\]") {
        $reqId = $Matches[1]
        if ($reqId -ne "SecuritySubmodel") {
            $act = "actor"
            if ($line -match "pod/(actor-[a-z])-secsm") { $act = $Matches[1] }
            $dec = Decode-Base64Url $reqId
            if ($dec -match "^([a-zA-Z0-9_-]+?)(READ|CREATE|UPDATE|DELETE|EXECUTE)") {
                Write-Trace "5. SEC-SUBMODEL" "$act-aas -> $act-secsm (Mongo)" "GET /submodels/SecuritySubmodel: Lade Regel fuer Rolle=[$($Matches[1])] ($($Matches[2]))" "DarkYellow"
            }
        }
        return
    }

    # 6. Eclipse BaSyx AAS Repository RBAC Decision
    if ($line -match "-aas-" -and $line -match "SimpleRbacPermissionResolver") {
        $act = "actor"
        if ($line -match "pod/(actor-[a-z])-aas") { $act = $Matches[1] }
        $rolesStr = "keine"
        if ($line -match "roles:\s*\[([^\]]*)\]") {
            $filtered = ($Matches[1] -split ",") | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notin @("offline_access", "uma_authorization", "default-roles-basyx") }
            if ($filtered) { $rolesStr = ($filtered -join ",") }
        }
        $actionStr = "READ"
        if ($line -match "action:\s*([A-Z]+)") { $actionStr = $Matches[1] }
        $targetStr = "*"
        if ($line -match "(?:submodelIds|aasIds)=\[([^\]]+)\]") { $targetStr = $Matches[1] }

        if ($line -match "matching-rule\?:\s*Optional\.empty") {
            Write-Trace "6. BASYX-RBAC" "$act-secsm -> $act-aas" "Pruefe [$actionStr] auf [$targetStr] (Rollen=[$rolesStr]) -> BLOCKIERT (403)" "Red"
        } else {
            $matchedRole = $rolesStr
            if ($line -match "RbacRule\{role='([^']+)'") { $matchedRole = $Matches[1] }
            Write-Trace "6. BASYX-RBAC" "$act-secsm -> $act-aas" "Pruefe [$actionStr] auf [$targetStr] (Rollen=[$rolesStr]) -> ERLAUBT (Regel: $matchedRole)" "Green"
        }
        return
    }
}
