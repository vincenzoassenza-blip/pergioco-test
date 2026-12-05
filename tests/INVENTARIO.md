# Inventario dei test — ramo v41.23-test (02/12/2026)

Stesso lavoro portato dal ramo `v41.24-grafica`, con l'elenco adattato a questa versione (non c'è `db-test-v41.24.py` né i test della grafica B). Suite: 95 test (tolto `v41.1-identico.test.js`) in 114 s con 6 corsie.

Verdetti: UTILE = verifica comportamento o sicurezza attuale; AGGIORNATO/RIMOSSO/NUOVO = modificato in questo lavoro.
I controlli di versione/pin (APP_VERSION, `?v=`, cache SW) sono stati tolti dai singoli test e uniti in `invariants.test.js`.

## Confronto riga per riga (nessun vero duplicato da unire o togliere)

Le coppie che sembravano sovrapporsi coprono cose diverse; restano tutte UTILE:

- **v41.7-header / v41.13.1-header (+ unit):** la v41.7 controlla colori, logo, XSS della testata e i valori non validi; la v41.13.1 controlla il menu dell'avatar, il cambio modalità e il cerchio della foto. Si incrociano solo su «Esci/modalità fuori dalla barra» e «Profilo dal menu».
- **v40.5.1 / v41.8.1-noflash:** la v40.5.1 cerca elementi precisi della vecchia pagina Giochi e prova anche con la cache del service worker; la v41.8.1-noflash controlla che, passando da una scheda all'altra, non compaia un fotogramma col layout precedente (tutte le schede, socio e staff).
- **v40.5 / v41.8-giochi:** filtri, copertine e XSS dei nomi vs striscia «Oggi», testi dalla config e tavolo pieno.
- **v40.6 / v41.13.3-agenda:** elenco per giorno, Siediti e foglio «Apri un tavolo» vs schede compatte, menu ⋯ e tendina Tipo.
- **v40.1b / v40.3:** Classifica XP richiudibile e paginazione vs statistiche admin in fondo e freccia unica.
- **v39.2 / fab-giochi:** «Apri un tavolo» in Agenda per tutti i soci vs «Aggiungi un gioco» solo staff e aree da 44 px.
- **v41.12.1-foto / v41.23-foto:** validazione del percorso e migrazione vs URL firmati, EXIF e cache.
- **unità dei sondaggi (v41.13, 13.2, 14.4, 14.5):** ogni file verifica una correzione SQL diversa, non si ripetono.
- **v41.8.1.test.js / v41.8-giochi:** un punto in comune (la striscia «Oggi»); il resto della v41.8.1 è Agenda per giorno, data in Partita, Record, livello e ricerca dei codici.

Togliiti i controlli sul numero di versione rimasti in v40.4, v40.5 e v40.5.1 (già coperti da `invariants.test.js`).

## Modifiche su questo ramo

| Voce | Verdetto | Nota |
|---|---|---|
| `invariants.test.js` | NUOVO | unisce i controlli di versione/pin/SW/ordine script/sintassi ripetuti in ~35 test |
| `v41.1-identico.test.js` | RIMOSSO | era sempre saltato (`_ver!=='41.\\d+'` confrontava stringa e regex) e avrebbe confrontato con `main`, non con v41.0 |
| `v41.8-giochi.test.js` | AGGIORNATO | attese fisse sostituite da attese per condizione |
| `v41.8.1.test.js` | AGGIORNATO | attese fisse sostituite da attese per condizione |
| `v41.8.1-noflash.test.js` | AGGIORNATO | attesa di stabilità a rAF al posto dei `waitForTimeout` fissi |
| `v41.14-config.test.js` | AGGIORNATO | attese per condizione; radice «vecchia» da `git archive 09ada94` invece di `/tmp` |
| `screenshots-profilo.js`, `screenshots-giochi.js` | AGGIORNATO | attese per condizione al posto di pause fisse (usati dai test più lenti) |
| tutti i test Playwright | AGGIORNATO | porta spostata con `P()` per le corsie parallele |
| resto dei test a schermo / unit | UTILE | tenuti, complementari come sopra |

## Prove sul database di TEST (fuori da `test-all.sh`, `scripts/test-db.sh`)

- `db-test-v41.23.py` — RLS/foto/tessera/«Ci sono» (transazione annullata) — AGGIORNATO (stato tessera dipendente dai dati)
- `db-test-sicurezza.py` — NUOVO, sola lettura: search_path, anon, RLS, `require_privacy_ok` (e `members_directory` se presente sul DB di TEST)
