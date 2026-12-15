// Ambiente di TEST (generato da scripts/config-ambiente-test.py): non usare questi valori per l'app ufficiale.
window.PERGIOCO_TEST=true;
// CONFIGURAZIONE UNICA dell'associazione (v41.25). Questo è il file di PerGioco; per un'altra associazione lo genera
// scripts/crea-sito-associazione.py. Contiene solo valori PUBBLICI: la chiave deve essere la publishable/anon (sb_publishable_... o eyJ...), MAI la secret.
// Con supabaseAnonKey vuota l'app funziona in modalita' locale come prima.
// Valori mancanti = default neutri nel codice (brand.js, oggetto CFG): nessun dato di PerGioco sta nel codice.
window.PERGIOCO_CONFIG={
 supabaseUrl:"https://oosqsjbtlixufqscdwou.supabase.co",
 supabaseAnonKey:"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9vc3FzamJ0bGl4dWZxc2Nkd291Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ5MzI2NjYsImV4cCI6MjExMDUwODY2Nn0.J-lYfDZT8unDZ7-wkg4uZRCAIRYusjvWd5c_J88r3g4",
 appUrl:"https://app.pergioco.org",
 nome:"PerGioco",                       // nome breve (intestazione, messaggi)
 nomeCompleto:"PerGioco APS",           // ente / titolare del trattamento
 motto:"Gioca, prenota, condividi",
 intestazioneWordmark:"img/scritta-intestazione.svg", // v41.29.4: scritta PERGIOCO del logo 2027 (vettoriale, bianca) al posto del nome nell'intestazione; assente = nome come testo
 citta:"Ragusa",
 instagram:"pergiocoets",
 email:"info@pergioco.org",
 emailPrivacy:"privacy@pergioco.org",
 enteCf:"92052290886",
 enteSede:"Via Alessandro Volta 26, 97100 Ragusa",
 title:"PerGioco – Gioca, prenota, condividi",
 themeColor:"#14254a",
 moduli:{coppa:"Coppa Antero",sfida:"Sfida di Antero"},   // nomi predefiniti dei moduli (modificabili dall'app)
 softwareTesto:"Il software è stato realizzato e viene mantenuto da Vincenzo Assenza, che lo concede all'associazione in uso gratuito. Vincenzo Assenza resta titolare dei diritti sul codice,",
 lore:{santo:"Sant'Antero",festa:"01-03",antero:"antero",anteri:"anteri"}
};
