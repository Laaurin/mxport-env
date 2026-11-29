#!/usr/bin/env bash
# ==============================================================================
# live-trace.sh
# 1-Terminal Live Architecture Trace Monitor (macOS / Linux)
#
# Preserves 100% original Docker images (Eclipse BaSyx, Keycloak, Leo STS,
# Company Lookup), hides all raw/noisy logs (healthchecks, keepalives,
# stacktraces, Base64 strings) and prints every architectural step in a
# single uniform format.
# ==============================================================================
set -euo pipefail

NAMESPACE="${1:-dataspace}"

echo "=========================================================================================="
echo "  6-ACTOR DATASPACE - LIVE ARCHITECTURE TRACE MONITOR (1-Terminal Ansicht)"
echo "  Alle 6 Dienste (Lookup -> Keycloak -> Gateway -> STS -> SecSM -> BaSyx AAS) aktiv."
echo "  Original-Container bleiben unveraendert; Healthchecks & Roh-Logs sind ausgeblendet."
echo "=========================================================================================="
echo ""

kubectl logs -f --tail=0 --prefix=true --max-log-requests=35 -n "$NAMESPACE" \
  -l "app in (company-lookup, keycloak, actor-a-gateway, actor-b-gateway, actor-c-gateway, actor-d-gateway, actor-e-gateway, actor-f-gateway, actor-d-secsm, actor-e-secsm, actor-a-aas, actor-b-aas, actor-c-aas, actor-d-aas, actor-e-aas, actor-f-aas)" 2>/dev/null \
| python3 -u -c '
import sys, re, base64
from datetime import datetime

def b64_decode(s):
    try:
        s = s.strip()
        pad = (4 - len(s) % 4) % 4
        return base64.urlsafe_b64decode(s + "=" * pad).decode("utf-8", errors="ignore")
    except Exception:
        return s

def now():
    return datetime.now().strftime("%H:%M:%S")

def emit(step, component, msg):
    print(f"[{now()}] | {step:<16} | {component:<16} | {msg}", flush=True)

for raw_line in sys.stdin:
    line = raw_line.strip()
    if not line:
        continue

    # 1. Company Lookup Discovery (GET /api/v2/companies?asset_id=...)
    if "company-lookup" in line and "GET /api/v2/companies" in line:
        m = re.search(r"asset_id=([^&\s\"]+)", line)
        status_m = re.search(r"HTTP/1\.[01]\"\s+(\d+)", line)
        status = status_m.group(1) if status_m else "200"
        if m:
            urn = b64_decode(m.group(1))
            print("------------------------------------------------------------------------------------------", flush=True)
            emit("1. DISCOVERY", "company-lookup", f"Suche Endpunkt fuer URN [{urn}] -> HTTP {status}")
        continue

    # 2. Keycloak Identity Provider Token Issuance (type="CLIENT_LOGIN")
    if "keycloak" in line and "CLIENT_LOGIN" in line:
        realm_m = re.search(r"realmId=\"?([^\",\s]+)\"?", line)
        client_m = re.search(r"clientId=\"?([^\",\s]+)\"?", line)
        realm = realm_m.group(1) if realm_m else "unbekannt"
        client = client_m.group(1) if client_m else "unbekannt"
        if realm != "BaSyx" and client != "workstation-1":
            emit("2. KEYCLOAK-IDP", "keycloak", f"Stelle Quell-JWT aus fuer Realm=[{realm}] Client=[{client}] (client_credentials)")
        continue

    # 3 & 4 & 7. Structured Gateway & STS Trace ([ARCH-TRACE]|...)
    if "[ARCH-TRACE]|" in line:
        payload = line.split("[ARCH-TRACE]|", 1)[1]
        parts = payload.split("|")
        kind = parts[0] if len(parts) > 0 else ""
        actor = parts[1] if len(parts) > 1 else ""
        kv = {}
        for p in parts[2:]:
            if "=" in p:
                k, v = p.split("=", 1)
                kv[k] = v
            else:
                kv["REQ"] = p

        if kind == "GATEWAY_IN":
            urn = kv.get("URN", "/")
            iss = kv.get("ISS", "unbekannt")
            roles = kv.get("ROLES", "keine")
            emit("3. GATEWAY-IN", f"{actor}-gw", f"Ziel=[{urn}] | Quell-Token=[{iss}] | Rollen=[{roles}]")
        elif kind == "STS_EXCHANGE":
            src_iss = kv.get("SRC_ISS", "")
            dst_aud = kv.get("DST_AUD", "")
            roles = kv.get("ROLES", "")
            emit("4. TOKEN-STS", f"{actor}-sts", f"RFC 8693 Tausch: [{src_iss}] -> STS-Ziel-Token (aud={dst_aud}, Rollen=[{roles}])")
        elif kind == "GATEWAY_OUT":
            status = kv.get("STATUS", "")
            urn = kv.get("URN", "")
            verdict = "ZUGRIFF ERLAUBT" if status.startswith("2") else ("ZUGRIFF VERWEIGERT" if status in ("401", "403") else "ANTWORT")
            emit("7. HTTP-RESULT", f"{actor}-gw", f"HTTP {status} ({verdict}) fuer [{urn}]")
        continue

    # 5. BaSyx Security Submodel (MongoDB RBAC Rule Lookup)
    if "-secsm-" in line and "SubmodelTargetPermissionVerifier" in line and "requested: [" in line:
        m_pod = re.search(r"pod/(actor-[a-z]-secsm)", line)
        comp = m_pod.group(1) if m_pod else "actor-secsm"
        m_req = re.search(r"requested:\s*\[([^\]]+)\]", line)
        if m_req and m_req.group(1) != "SecuritySubmodel":
            dec = b64_decode(m_req.group(1))
            role_m = re.match(r"^([a-zA-Z0-9_-]+?)(READ|CREATE|UPDATE|DELETE|EXECUTE)", dec)
            if role_m:
                emit("5. SEC-SUBMODEL", comp, f"MongoDB RBAC-Regelabfrage fuer Rolle=[{role_m.group(1)}] Aktion=[{role_m.group(2)}]")
        continue

    # 6. Eclipse BaSyx AAS Repository RBAC Decision
    if "-aas-" in line and "SimpleRbacPermissionResolver" in line:
        m_pod = re.search(r"pod/(actor-[a-z]-aas)", line)
        comp = m_pod.group(1) if m_pod else "actor-aas"
        roles_m = re.search(r"roles:\s*\[([^\]]*)\]", line)
        action_m = re.search(r"action:\s*([A-Z]+)", line)
        target_m = re.search(r"(?:submodelIds|aasIds)=\[([^\]]+)\]", line)
        raw_roles = [r.strip() for r in (roles_m.group(1).split(",") if roles_m else []) if r.strip() and r.strip() not in ("offline_access", "uma_authorization", "default-roles-basyx")]
        roles_str = ",".join(raw_roles) if raw_roles else "keine"
        action_str = action_m.group(1) if action_m else "READ"
        target_str = target_m.group(1) if target_m else "*"

        if "matching-rule?: Optional.empty" in line:
            emit("6. BASYX-RBAC", comp, f"Pruefe [{action_str}] auf [{target_str}] mit Rollen=[{roles_str}] -> BLOCKIERT (Keine Regel)")
        else:
            rule_role_m = re.search(r"RbacRule\{role=\x27([^\x27]+)\x27", line)
            matched_role = rule_role_m.group(1) if rule_role_m else roles_str
            emit("6. BASYX-RBAC", comp, f"Pruefe [{action_str}] auf [{target_str}] mit Rollen=[{roles_str}] -> ERLAUBT (Regel: {matched_role})")
        continue
'
