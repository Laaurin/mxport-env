# ==============================================================================
# live-trace.ps1
# 1-Terminal Live Architecture Trace Monitor (Windows PowerShell 5.1 & 7+)
#
# Preserves 100% original Docker images (Eclipse BaSyx, Keycloak, Leo STS,
# Company Lookup), hides all raw/noisy logs (healthchecks, keepalives,
# stacktraces, Base64 strings) and prints every architectural step in a
# single uniform format.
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

function Write-Trace([string]$step, [string]$comp, [string]$msg, [string]$color = "White") {
    $ts = (Get-Date).ToString("HH:mm:ss")
    $line = ("[{0}] | {1,-16} | {2,-16} | {3}" -f $ts, $step, $comp, $msg)
    Write-Host $line -ForegroundColor $color
}

Write-Host "==========================================================================================" -ForegroundColor Cyan
Write-Host "  6-ACTOR DATASPACE - LIVE ARCHITECTURE TRACE MONITOR (1-Terminal Ansicht)" -ForegroundColor Cyan
Write-Host "  Alle 6 Dienste (Lookup -> Keycloak -> Gateway -> STS -> SecSM -> BaSyx AAS) aktiv." -ForegroundColor Gray
Write-Host "  Original-Container bleiben unveraendert; Healthchecks & Roh-Logs sind ausgeblendet." -ForegroundColor Gray
Write-Host "==========================================================================================" -ForegroundColor Cyan
Write-Host ""

$selector = "app in (company-lookup, keycloak, actor-a-gateway, actor-b-gateway, actor-c-gateway, actor-d-gateway, actor-e-gateway, actor-f-gateway, actor-d-secsm, actor-e-secsm, actor-a-aas, actor-b-aas, actor-c-aas, actor-d-aas, actor-e-aas, actor-f-aas)"

kubectl logs -f --tail=0 --prefix=true --max-log-requests=35 -n $Namespace -l $selector 2>$null | ForEach-Object {
    $line = $_
    if ([string]::IsNullOrWhiteSpace($line)) { return }

    # 1. Company Lookup Discovery
    if ($line -match "company-lookup" -and $line -match "GET /api/v2/companies") {
        if ($line -match "asset_id=([^&\s`"]+)") {
            $urn = Decode-Base64Url $Matches[1]
            $status = "200"
            if ($line -match "HTTP/1\.[01]`"\s+(\d+)") { $status = $Matches[1] }
            Write-Host "------------------------------------------------------------------------------------------" -ForegroundColor DarkGray
            Write-Trace "1. DISCOVERY" "company-lookup" "Suche Endpunkt fuer URN [$urn] -> HTTP $status" "Cyan"
        }
        return
    }

    # 2. Keycloak Identity Provider Token Issuance (type="CLIENT_LOGIN")
    if ($line -match "keycloak" -and $line -match "CLIENT_LOGIN") {
        $realm  = "unbekannt"
        $client = "unbekannt"
        if ($line -match "realmId=`"?([^`",\s]+)`"?")  { $realm  = $Matches[1] }
        if ($line -match "clientId=`"?([^`",\s]+)`"?") { $client = $Matches[1] }
        if ($realm -ne "BaSyx" -and $client -ne "workstation-1") {
            Write-Trace "2. KEYCLOAK-IDP" "keycloak" "Stelle Quell-JWT aus fuer Realm=[$realm] Client=[$client] (client_credentials)" "Blue"
        }
        return
    }

    # 3, 4, 7. Structured Gateway & STS Trace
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
            Write-Trace "3. GATEWAY-IN" "$actor-gw" "Ziel=[$urn] | Quell-Token=[$iss] | Rollen=[$roles]" "Yellow"
        } elseif ($kind -eq "STS_EXCHANGE") {
            $srcIss = $kv["SRC_ISS"]
            $dstAud = $kv["DST_AUD"]
            $roles  = $kv["ROLES"]
            Write-Trace "4. TOKEN-STS" "$actor-sts" "RFC 8693 Tausch: [$srcIss] -> STS-Ziel-Token (aud=$dstAud, Rollen=[$roles])" "Magenta"
        } elseif ($kind -eq "GATEWAY_OUT") {
            $status = $kv["STATUS"]
            $urn    = $kv["URN"]
            if ($status -match "^2") {
                Write-Trace "7. HTTP-RESULT" "$actor-gw" "HTTP $status (ZUGRIFF ERLAUBT) fuer [$urn]" "Green"
            } elseif ($status -eq "401" -or $status -eq "403") {
                Write-Trace "7. HTTP-RESULT" "$actor-gw" "HTTP $status (ZUGRIFF VERWEIGERT) fuer [$urn]" "Red"
            } else {
                Write-Trace "7. HTTP-RESULT" "$actor-gw" "HTTP $status fuer [$urn]" "White"
            }
        }
        return
    }

    # 5. BaSyx Security Submodel (MongoDB RBAC Rule Lookup)
    if ($line -match "-secsm-" -and $line -match "SubmodelTargetPermissionVerifier" -and $line -match "requested:\s*\[([^\]]+)\]") {
        $reqId = $Matches[1]
        if ($reqId -ne "SecuritySubmodel") {
            $comp = "actor-secsm"
            if ($line -match "pod/(actor-[a-z]-secsm)") { $comp = $Matches[1] }
            $dec = Decode-Base64Url $reqId
            if ($dec -match "^([a-zA-Z0-9_-]+?)(READ|CREATE|UPDATE|DELETE|EXECUTE)") {
                Write-Trace "5. SEC-SUBMODEL" $comp "MongoDB RBAC-Regelabfrage fuer Rolle=[$($Matches[1])] Aktion=[$($Matches[2])]" "DarkYellow"
            }
        }
        return
    }

    # 6. Eclipse BaSyx AAS Repository RBAC Decision
    if ($line -match "-aas-" -and $line -match "SimpleRbacPermissionResolver") {
        $comp = "actor-aas"
        if ($line -match "pod/(actor-[a-z]-aas)") { $comp = $Matches[1] }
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
            Write-Trace "6. BASYX-RBAC" $comp "Pruefe [$actionStr] auf [$targetStr] mit Rollen=[$rolesStr] -> BLOCKIERT (Keine Regel)" "Red"
        } else {
            $matchedRole = $rolesStr
            if ($line -match "RbacRule\{role='([^']+)'") { $matchedRole = $Matches[1] }
            Write-Trace "6. BASYX-RBAC" $comp "Pruefe [$actionStr] auf [$targetStr] mit Rollen=[$rolesStr] -> ERLAUBT (Regel: $matchedRole)" "Green"
        }
        return
    }
}
