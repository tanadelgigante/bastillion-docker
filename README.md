# Bastillion Docker

Overview
--------
Questo repository fornisce un'immagine Docker e script di entrypoint per eseguire Bastillion in locale con persistenza:
- persist volume `./data` montato su `/opt/bastillion/jetty/bastillion/WEB-INF/classes` (contiene keydb, jceks, altri file generati)
- entrypoint intelligente che copia i class file originali nella mount al primo avvio, abilita l'HTTP connector, e gestisce l'inizializzazione H2 cifrata in modo non-interattivo.

Important: non committare file sensibili (bastillion.jceks, keydb). Usa backup e docker secrets in produzione.

Prerequisiti
------------
- Docker e docker-compose installati (Windows: Docker Desktop)
- Directory di lavoro: `n:\git\devel\bastillion-docker`
- Assicurati che le cartelle host abbiano i permessi adeguati

File principali
---------------
- Dockerfile — costruisce immagine, salva snapshot di `/WEB-INF/classes` in `/opt/orig_classes`
- docker-entrypoint.sh — logica di bootstrap, init DB, restore classi, persist keystore, abilita HTTP connector
- init-db.expect — script expect per automatizzare il prompt della password al primo avvio
- docker-compose.yaml — configurazione per build/run
- README.md — questo file
- LICENSE — licenza GPL v3 (o collegamento al testo ufficiale)

Quick start (primo avvio)
------------------------
1. Crea la directory per la persistenza e assegna permessi:
   - Windows (PowerShell): `mkdir .\data`  
     assicurati che l'utente Docker abbia accesso alla cartella
   - Linux:
     ```
     mkdir -p ./data
     sudo chown -R $(id -u):$(id -g) ./data
     ```

2. Imposta la password DB in modo sicuro (non committare nel repo). Temporaneamente:
   - Modifica `docker-compose.yaml` o esporta variabile d'ambiente:
     ```
     export BAST_DB_PASSWORD="ScegliUnaPasswordSicura"
     ```

3. Build & primo avvio (mostra log per debug):
   ```
   docker-compose up --build
   ```
   - L'entrypoint copierà i class file originali in `./data` se vuota.
   - Se `BAST_DB_PASSWORD` fornita, l'entrypoint esegue `init-db.expect` per creare il DB cifrato e generare la jceks.
   - Dopo l'init vedrai i file creati in `./data/keydb` e la jceks in `./data`.

4. Verifica:
   ```
   ls -la ./data
   docker-compose logs -f bastillion
   ```

Subsequent runs (riavvii)
-------------------------
- Dopo il primo avvio i file (DB+jceks) sono in `./data` e saranno riutilizzati.
- Avvia in background:
  ```
  docker-compose up -d
  ```
- Se il DB è cifrato, l'entrypoint fornirà la password su stdin (usa la variabile `BAST_DB_PASSWORD`) in modo persistente.

Mounting note
-------------
- Montiamo tutta la directory `WEB-INF/classes` su host (`./data`) per garantire che tutto ciò che l'app genera sia persistente.
- Non montare un file singolo vuoto (es. `bastillion.jceks`) — un file vuoto sull'host sovrascrive quello del container e causa errori.
- Se preferisci separare, puoi montare:
  - `./data:/opt/bastillion/jetty/bastillion/WEB-INF/classes`
  - o separare DB e keystore in cartelle diverse e adattare l'entrypoint.

Backup & restore
----------------
- Backup directory `./data` regolarmente (contiene DB e chiavi sensibili).
- Per recuperare jceks/db da un container precedente:
  ```
  docker cp <old_container>:/opt/bastillion/jetty/bastillion/WEB-INF/classes ./recovered_classes
  ```
- Per estrarre dalla immagine:
  ```
  docker create --name tmp imgname:tag
  docker cp tmp:/opt/bastillion/jetty/bastillion/WEB-INF/classes ./recovered_classes
  docker rm tmp
  ```

Troubleshooting
---------------
- "No line found" / Scanner.nextLine: significa che Bastillion si aspetta input da stdin. Assicurati che `BAST_DB_PASSWORD` sia impostata o avvia container in interactive per inserire password al primo start.
- AEADBadTagException: la jceks o la password DB non corrispondono a quelle dell'originale. Ripristina la jceks corretta dal backup/container precedente.
- ClassNotFound (es. AuthFilter): succede se mount host è vuota; l'entrypoint copia i class file originali dalla snapshot `/opt/orig_classes` nella mount al primo start.
- Connection refused su porta mappata: verifica mapping `docker-compose ps` e le porte interne con:
  ```
  docker-compose exec bastillion ss -tlnp | grep java
  docker-compose exec bastillion cat /opt/bastillion/jetty/start.ini | grep -E "module=http|jetty.http.port|jetty.http.host" -n
  ```

Security notes
--------------
- Non lasciare `BAST_DB_PASSWORD` in chiaro nel file `docker-compose.yaml` in repo.
- Usa Docker secrets o variabili d'ambiente sicure in produzione.
- Proteggi e cripta i backup del keystore/jceks; senza il keystore i dati cifrati non possono essere recuperati.

Developer / maintenance
-----------------------
- Per aggiornare Bastillion: rebuild l'immagine (`docker-compose build --no-cache`) — l'entrypoint usa `/opt/orig_classes` snapshot creato al build time.
- Se modifichi la struttura dei file della release upstream, verifica `/opt/orig_classes` dopo il build.
- Mantieni backup e note su quale password DB è stata usata al primo avvio; senza corrispondenza la decrittazione fallirà.

### Contributing
Le contribuzioni sono benvenute! Fai un fork del repository e invia pull request per miglioramenti o correzioni di bug.

### License
Questo progetto è concesso in licenza sotto la GPL 3.0 License. Vedi il file [LICENSE](LICENSE) per i dettagli.

### Disclaimer
Questo progetto è rilasciato "as-is" e l'autore non è responsabile per danni, errori o uso improprio.

## Contact
Per maggiori informazioni, visita [https://github.com/tanadelgigante/bastillion-docker](https://github.com/tanadelgigante/bastillion-docker).
