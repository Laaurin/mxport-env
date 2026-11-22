<script setup lang="ts">
import { ref } from 'vue';
import type { ActorDefinition, ExecutionResult } from '../services/dataspace-client';

defineProps<{
  actor: ActorDefinition;
  result: ExecutionResult | null;
  activeRoles: string[];
  exchangedRoles: string[];
}>();

const expanded = ref(true);
const showStep3Details = ref(false);
const showStep4Details = ref(false);
</script>

<template>
  <section class="panel-card">
    <div
      class="panel-header-row panel-header-clickable"
      @click="expanded = !expanded"
    >
      <h2 class="panel-title">Datenraum-Ablauf (Input / Output je Schritt)</h2>

      <button
        type="button"
        class="btn btn-sm"
        @click.stop="expanded = !expanded"
      >
        {{ expanded ? 'Ablauf einklappen' : 'Ablauf anzeigen' }}
      </button>
    </div>

    <div v-if="expanded && result" class="steps-grid">
      <!-- Schritt 1: Asset-Referenz -->
      <div class="step-card">
        <div class="step-title">1. Referenz / URN</div>

        <div class="io-section">
          <div class="io-heading">Input</div>
          <div class="io-value">{{ result.originHint }}</div>
        </div>

        <div class="io-section">
          <div class="io-heading">Output</div>
          <div class="io-mono">{{ result.targetUrn }}</div>
          <div class="io-sub">Base64Url: {{ result.lookupStep.encodedQuery }}</div>
        </div>
      </div>

      <!-- Schritt 2: Company Lookup -->
      <div class="step-card">
        <div class="step-title">2. Company Lookup</div>

        <div class="io-section">
          <div class="io-heading">Input</div>
          <a
            :href="result.lookupStep.directLookupUrl"
            target="_blank"
            rel="noopener noreferrer"
            class="ext-link break-all"
          >
            {{ result.lookupStep.directLookupUrl }}
          </a>
        </div>

        <div class="io-section">
          <div class="io-heading">Output</div>
          <div class="io-value">{{ result.lookupStep.company?.name || 'Nicht gefunden' }}</div>
          <a
            v-if="result.lookupStep.aasRepositoryUrl"
            :href="result.lookupStep.aasRepositoryUrl"
            target="_blank"
            rel="noopener noreferrer"
            class="ext-link break-all"
          >
            {{ result.lookupStep.aasRepositoryUrl }}
          </a>
        </div>
      </div>

      <!-- Schritt 3: Gateway & STS -->
      <div class="step-card">
        <div class="step-title-row">
          <span class="step-title-text">3. Gateway &amp; Token-Exchange</span>
          <button
            type="button"
            class="btn-link-toggle"
            @click="showStep3Details = !showStep3Details"
          >
            {{ showStep3Details ? 'Details ausblenden' : 'Genauer erklären' }}
          </button>
        </div>

        <div class="io-section">
          <div class="io-heading">Input (Keycloak-Quell-Token)</div>
          <template v-if="result.sourceJwt">
            <div class="io-mono">{{ result.sourceJwt.payload?.iss }}</div>
            <div class="io-sub">
              Client: <code>{{ actor.clientId }}</code> | Rollen:
              <strong>{{ activeRoles.join(', ') || 'keine' }}</strong>
            </div>
          </template>
          <template v-else>
            <div class="io-mono">Kein Token (Öffentlicher Aufrufer {{ actor.name }})</div>
            <div class="io-sub">Rollen: keine</div>
          </template>
        </div>

        <div class="io-section">
          <div class="io-heading">Output (STS-Ziel-Token)</div>
          <template v-if="result.exchangedJwt">
            <div class="io-mono">{{ result.exchangedJwt.payload?.iss }}</div>
            <div class="io-sub">
              Audience: <code>{{ result.exchangedJwt.payload?.aud }}</code> | Übernommene Rollen:
              <strong>{{ exchangedRoles.join(', ') || 'keine' }}</strong>
            </div>
          </template>
          <div v-else-if="result.status === 401" class="io-sub">
            Kein STS-Token ausgestellt (Gateway lehnt unauthentifizierten Aufruf mit HTTP 401 ab)
          </div>
          <div v-else class="io-sub">
            Kein Token-Tausch nötig (Ziel-Repository auf {{ result.lookupStep.resolvedHost }} ist öffentlich)
          </div>
        </div>

        <div v-if="showStep3Details" class="details-drawer">
          <div class="detail-item">
            <div class="detail-label">Woher kommt das Keycloak-Token?</div>
            <div class="detail-text">
              <template v-if="actor.hasAuth">
                <strong>{{ actor.name }}</strong> authentifiziert sich vor dem Datenraum-Zugriff per OAuth2
                <code>client_credentials</code> (Client: <code>{{ actor.clientId }}</code>) an seinem
                <strong>eigenen Keycloak-Realm</strong>
                (<code>http://keycloak.localhost/realms/{{ actor.realm }}/protocol/openid-connect/token</code>).
              </template>
              <template v-else>
                <strong>{{ actor.name }}</strong> besitzt keinen eigenen Keycloak-Realm und sendet Anfragen ohne
                Bearer-Token.
              </template>
            </div>
          </div>

          <div class="detail-item">
            <div class="detail-label">Wofür sind die Rollen im Token wichtig?</div>
            <div class="detail-text">
              Die Rollen (<code>{{ activeRoles.join(', ') || 'keine' }}</code>) bilden die verifizierten
              Geschäftsbeziehungen im Datenraum ab (z.&nbsp;B. <code>customer-d</code> = Käufer der Fräsmaschine von D;
              <code>customer-e</code> = Käufer des Zahnrads von E; <code>partner-d</code> = Entwicklungspartner). Ohne
              passende Rolle verweigert das Ziel-Repository geschützte Teilmodelle.
            </div>
          </div>

          <div class="detail-item">
            <div class="detail-label">Warum der Tausch in ein STS-Token (RFC 8693)?</div>
            <div class="detail-text">
              Das BaSyx-Repository von <strong>{{ result.lookupStep.resolvedHost }}</strong> akzeptiert nur Tokens, die
              von seinem eigenen lokalen <strong>MX-Port Leo STS</strong> für die Audience <code>basyx</code>
              ausgestellt wurden. Das vorgeschaltete OpenResty-Gateway reicht das fremde Keycloak-Token an das lokale
              STS weiter; dieses prüft die Signatur per JWKS bei Keycloak und stellt das
              <strong>STS-Ziel-Token</strong> inklusive der validierten Rollen aus.
            </div>
          </div>
        </div>
      </div>

      <!-- Schritt 4: Ziel-Repository & RBAC -->
      <div class="step-card">
        <div class="step-title-row">
          <span class="step-title-text">4. Repository &amp; Zugriffsprüfung</span>
          <button
            type="button"
            class="btn-link-toggle"
            @click="showStep4Details = !showStep4Details"
          >
            {{ showStep4Details ? 'Details ausblenden' : 'Genauer erklären' }}
          </button>
        </div>

        <div class="io-section">
          <div class="io-heading">Input (Endpunkt aus 2 + URN aus 1 + STS-Token aus 3)</div>
          <a
            :href="result.directUrl"
            target="_blank"
            rel="noopener noreferrer"
            class="ext-link break-all"
          >
            {{ result.directUrl }}
          </a>
          <div class="io-sub">
            <template v-if="result.exchangedJwt">
              Auth-Header: <code>Bearer &lt;STS-Ziel-Token&gt;</code> mit Rolle(n)
              <strong>{{ exchangedRoles.join(', ') || 'keine' }}</strong>
            </template>
            <template v-else-if="result.sourceJwt">
              Auth-Header: Öffentlicher Aufruf (Ziel benötigt kein STS-Token)
            </template>
            <template v-else>
              Auth-Header: Kein Token mitgesendet (anonym)
            </template>
          </div>
        </div>

        <div class="io-section">
          <div class="io-heading">Output (Ergebnis)</div>
          <div class="io-status">
            HTTP {{ result.status }} —
            {{ result.status >= 200 && result.status < 300 ? 'Zugriff erlaubt' : 'Zugriff verweigert' }}
          </div>
          <div class="io-sub">
            Vom Ursprungs-Repository geladen ({{ result.durationMs }} ms)
          </div>
        </div>

        <div v-if="showStep4Details" class="details-drawer">
          <div class="detail-item">
            <div class="detail-label">1. Wie spielt das STS-Token aus Schritt 3 hier mit?</div>
            <div class="detail-text">
              <template v-if="result.exchangedJwt">
                Das OpenResty-Gateway von <strong>{{ result.lookupStep.resolvedHost }}</strong> ersetzt im HTTP-Request
                das ursprüngliche Keycloak-Token durch das <strong>STS-Ziel-Token aus Schritt 3</strong>
                (<code>iss: {{ result.exchangedJwt.payload?.iss }}</code>, <code>aud: basyx</code>) und leitet den
                Aufruf intern an das BaSyx AAS-Environment weiter.
              </template>
              <template v-else-if="result.status === 401">
                Da kein gültiges Token vorlag, hat bereits das OpenResty-Gateway den Request vor dem STS/BaSyx mit
                <strong>HTTP 401 Unauthorized</strong> abgewiesen.
              </template>
              <template v-else>
                Das Ziel-Repository auf <strong>{{ result.lookupStep.resolvedHost }}</strong> ist öffentlich; das
                Gateway leitet den Request direkt ohne STS-Token an BaSyx weiter.
              </template>
            </div>
          </div>

          <div class="detail-item">
            <div class="detail-label">2. Rollen-Abgleich im BaSyx Security Submodel</div>
            <div class="detail-text">
              <template v-if="result.exchangedJwt">
                BaSyx prüft die Signatur des STS-Ziel-Tokens, liest die darin enthaltenen Rollen
                (<code>{{ exchangedRoles.join(', ') || 'keine' }}</code>) aus und fragt live beim
                <strong>BaSyx Security Submodel</strong> (<code>/secsm</code>, gespeichert in MongoDB) an, ob eine Regel
                für diese Rolle die Aktion <code>READ</code> auf die URN <code>{{ result.targetUrn }}</code> erlaubt.
              </template>
              <template v-else>
                Für öffentliche Repositories findet keine Security-Submodel-Prüfung statt; alle Ressourcen sind frei
                lesbar.
              </template>
            </div>
          </div>

          <div class="detail-item">
            <div class="detail-label">3. Ergebnis der Entscheidung</div>
            <div class="detail-text">
              <template v-if="result.status >= 200 && result.status < 300">
                Autorisierung erfolgreich (<strong>HTTP {{ result.status }}</strong>): Die angefragte AAS- bzw.
                Submodel-Ressource wird als JSON ausgeliefert.
              </template>
              <template v-else-if="result.status === 403">
                Zugriff verweigert (<strong>HTTP 403 Forbidden</strong>): Das STS hat das Token zwar erfolgreich
                umgetauscht, aber die Rolle(n) <code>{{ exchangedRoles.join(', ') || 'keine' }}</code> besitzen im
                Security Submodel keine Leseberechtigung für <code>{{ result.targetUrn }}</code>.
              </template>
              <template v-else>
                Zugriff abgelehnt (<strong>HTTP {{ result.status }}</strong>): Authentifizierung fehlgeschlagen.
              </template>
            </div>
          </div>
        </div>
      </div>
    </div>
  </section>
</template>

<style scoped>
.steps-grid {
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  gap: 1rem;
  border-top: 1px solid var(--border-default);
  padding-top: 1rem;
  align-items: start;
}

@media (max-width: 1150px) {
  .steps-grid {
    grid-template-columns: repeat(2, 1fr);
  }
}

@media (max-width: 680px) {
  .steps-grid {
    grid-template-columns: 1fr;
  }
}

.step-card {
  background-color: var(--bg-app);
  border: 1px solid var(--border-default);
  border-radius: var(--radius);
  padding: 1rem;
  display: flex;
  flex-direction: column;
  gap: 0.9rem;
}

.step-title {
  font-size: 1rem;
  font-weight: 700;
  color: var(--text-primary);
  padding-bottom: 0.5rem;
  border-bottom: 1px solid var(--border-default);
}

.step-title-row {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 0.5rem;
  padding-bottom: 0.5rem;
  border-bottom: 1px solid var(--border-default);
}

.step-title-text {
  font-size: 1rem;
  font-weight: 700;
  color: var(--text-primary);
}

.btn-link-toggle {
  background: none;
  border: none;
  padding: 0;
  font-size: 0.78rem;
  font-weight: 600;
  color: var(--accent);
  cursor: pointer;
  white-space: nowrap;
}

.btn-link-toggle:hover {
  text-decoration: underline;
}

.io-section {
  display: flex;
  flex-direction: column;
  gap: 0.25rem;
}

.io-heading {
  font-size: 0.78rem;
  font-weight: 600;
  text-transform: uppercase;
  letter-spacing: 0.04em;
  color: var(--text-secondary);
}

.io-value {
  font-size: 0.95rem;
  font-weight: 500;
  color: var(--text-primary);
}

.io-status {
  font-size: 1.05rem;
  font-weight: 700;
  color: var(--text-primary);
}

.io-mono {
  font-family: var(--font-mono);
  font-size: 0.88rem;
  color: var(--text-primary);
  word-break: break-all;
}

.io-sub {
  font-size: 0.84rem;
  color: var(--text-secondary);
  word-break: break-word;
  line-height: 1.4;
}

.io-sub code {
  font-family: var(--font-mono);
  font-size: 0.8rem;
  color: var(--text-primary);
}

.details-drawer {
  border-top: 1px solid var(--border-default);
  padding-top: 0.75rem;
  display: flex;
  flex-direction: column;
  gap: 0.65rem;
}

.detail-item {
  display: flex;
  flex-direction: column;
  gap: 0.18rem;
}

.detail-label {
  font-size: 0.78rem;
  font-weight: 700;
  color: var(--text-primary);
}

.detail-text {
  font-size: 0.82rem;
  color: var(--text-secondary);
  line-height: 1.45;
}

.detail-text code {
  font-family: var(--font-mono);
  font-size: 0.78rem;
  color: var(--text-primary);
}

.break-all {
  word-break: break-all;
}
</style>
