# Signaling su Cloudflare

Worker con **Durable Objects** che espone lo stesso sottoinsieme dell'API REST del Firebase Realtime Database usato dalle app (GET, PUT, DELETE su percorsi `.json` e ascolto con `text/event-stream`), più `/v1/ice.json` con credenziali **TURN** temporanee di Cloudflare. Per passare da Firebase a qui basta cambiare l'indirizzo.

## Pubblicazione

```
npm ci
npx wrangler login
npx wrangler deploy
# facoltativo, per il TURN (Realtime, TURN keys nella dashboard di Cloudflare)
npx wrangler secret put TURN_KEY_ID
npx wrangler secret put TURN_KEY_API_TOKEN
```

Poi nel repository CieSign imposta la variabile `CIESIGN_SIGNALING_URL` all'indirizzo del Worker e cancella `CIESIGN_FIREBASE_API_KEY`.

Le app non hanno un account, quindi `/v1/ice.json` è pubblico. Il Worker limita le richieste a 6 al minuto per indirizzo e a 60 al minuto in totale (sezione `ratelimits` di `wrangler.toml`), e le credenziali valgono 30 minuti. Il conteggio di Cloudflare è approssimato e vale per ogni sede della rete, per cui conviene impostare anche un avviso di spesa nella dashboard.

## Collaudo in locale

```
npx wrangler dev --port 8787 --ip 127.0.0.1
cd ../../packages/ciesign_link
CIESIGN_TEST_SIGNALING_URL=http://127.0.0.1:8787 dart test -t servizio
```

Fonti: [Durable Objects](https://developers.cloudflare.com/durable-objects/), [limiti di frequenza](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/), [credenziali TURN](https://developers.cloudflare.com/realtime/turn/generate-credentials/), [REST API del Realtime Database](https://firebase.google.com/docs/reference/rest/database/).
