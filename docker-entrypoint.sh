#!/usr/bin/env bash
set -euo pipefail

# ENTRYPOINT robusto e documentato per:
# 1) ripristinare i class file originali nel caso la mount host (./classes) sia vuota
# 2) garantire che start.ini abbia il connector HTTP abilitato e impostato su 0.0.0.0:8081
# 3) gestire l'inizializzazione H2 cifrata (expect) solo al primo avvio quando keydb vuoto
# 4) persistere/riportare keystore/jceks generati sul host-mounted persisted directory
# 5) avviare Bastillion fornendo la password DB su stdin in modo persistente se il DB è cifrato

cd /opt/bastillion

# Percorsi usati dall'entrypoint
APP_CLASSES="/opt/bastillion/jetty/bastillion/WEB-INF/classes"   # posizione usata dall'app per classi e risorse
MOUNT_DIR="$APP_CLASSES/keydb"                                   # directory H2/keydb all'interno di classes
ORIG_CLASSES="/opt/orig_classes"                                 # snapshot delle classi prese al build time
PERSIST_DIR="/opt/bastillion/persisted_keys"                     # directory di persistenza per JCEKS/keystore (bind host)
DB_FILE="$MOUNT_DIR/bastillion.mv.db"                            # file DB h2 cifrato atteso
START_INI="/opt/bastillion/jetty/start.ini"                      # file start.ini di Jetty usato per abilitare connectors
EXPECTED_CLASS_REL="io/bastillion/common/filter/AuthFilter.class" # class che deve essere presente per l'app
EXPECTED_CLASS="$APP_CLASSES/$EXPECTED_CLASS_REL"

# Ensure directory structure exists (anche se mount host sovrascrive, creiamo i punti montaggio)
mkdir -p "$APP_CLASSES" "$MOUNT_DIR" "$ORIG_CLASSES" "$PERSIST_DIR"

# 1) Assicura che Jetty ascolti su HTTP: abilita --module=http e setta host/port.
#    Lo facciamo sempre all'avvio prima che Jetty venga lanciato per evitare che start.ini
#    venga lasciato in stato non desiderato da payload della release.
if [ -f "$START_INI" ]; then
  # Rimuoviamo eventuale abilitazione HTTPS che potrebbe impedire l'HTTP connector (opzionale)
  sed -i '/^--module=https/d' "$START_INI" || true
  # Abilitiamo il modulo HTTP se non già presente
  grep -q '^--module=http' "$START_INI" || echo '--module=http' >> "$START_INI"
  # Impostiamo host pubblico su 0.0.0.0 in modo che il bind sia raggiungibile dal container host
  if grep -q '^jetty.http.host=' "$START_INI"; then
    sed -i 's/^jetty.http.host=.*/jetty.http.host=0.0.0.0/' "$START_INI"
  else
    echo 'jetty.http.host=0.0.0.0' >> "$START_INI"
  fi
  # Impostiamo la porta HTTP (usiamo 8081 nel container per evitare conflitti)
  if grep -q '^jetty.http.port=' "$START_INI"; then
    sed -i 's/^jetty.http.port=.*/jetty.http.port=8081/' "$START_INI"
  else
    echo 'jetty.http.port=8081' >> "$START_INI"
  fi
fi

# 2) Se la mount host per classes è vuota (es. primo avvio con ./classes vuoto),
#    ripristiniamo i class file originali salvati in /opt/orig_classes.
#    Questo evita il problema "ClassNotFound" quando l'host monta una directory vuota.
if [ ! -f "$EXPECTED_CLASS" ]; then
  if [ -d "$ORIG_CLASSES" ] && [ -n "$(ls -A "$ORIG_CLASSES" 2>/dev/null || true)" ]; then
    echo "Mounted classes missing expected app classes; restoring originals into $APP_CLASSES"
    # Copia i file originali nella mount (se la mount è vuota sul host, questi verranno creati sul host)
    cp -a "$ORIG_CLASSES/." "$APP_CLASSES/" || true
  else
    echo "Warning: original classes snapshot $ORIG_CLASSES not present; cannot restore"
  fi
fi

# 3) Ripristina eventuali keystore/jceks precedentemente persistiti (se li abbiamo salvati su PERSIST_DIR)
#    Copia i file persistiti in APP_CLASSES solo se non esistono già (idempotente).
for k in "$PERSIST_DIR"/*; do
  [ -e "$k" ] || continue
  tgt="$APP_CLASSES/$(basename "$k")"
  if [ ! -e "$tgt" ]; then
    echo "Restoring persisted key $(basename "$k") -> $tgt"
    cp -a "$k" "$tgt"
  fi
done

# Assicuriamo permessi minimi (best-effort: su mount alcuni chown potrebbero fallire)
chown -R "$(id -u):$(id -g)" "$APP_CLASSES" "$MOUNT_DIR" "$PERSIST_DIR" 2>/dev/null || true
chmod -R u+rwX "$APP_CLASSES" "$MOUNT_DIR" "$PERSIST_DIR" 2>/dev/null || true

# 4) Inizializzazione DB:
#    - Se keydb è vuoto e BAST_DB_PASSWORD è definita, eseguiamo init non-interattivo tramite expect
#      (solo la prima volta; l'init genera H2 cifrato e potenzialmente bastillion.jceks).
#    - Se keydb non è vuoto, NON rieseguiamo l'init (evitiamo rigenerare chiavi).
if [ -z "$(ls -A "$MOUNT_DIR" 2>/dev/null || true)" ]; then
  if [ -n "${BAST_DB_PASSWORD:-}" ]; then
    echo "Initializing DB into $MOUNT_DIR ..."
    # init-db.expect avvia startBastillion.sh e manda le risposte attese; è fatto per funzionare solo la prima volta
    /usr/bin/expect /usr/local/bin/init-db.expect "$BAST_DB_PASSWORD"
    echo "Initialization completed."
    # Dopo init, persistiamo qualunque keystore/jceks generato nella directory persistente
    for f in "$APP_CLASSES"/*; do
      [ -e "$f" ] || continue
      case "$(basename "$f")" in
        *key*|*private*|*.pem|*.p12|*.jks|*.jceks|*keystore*)
          dst="$PERSIST_DIR/$(basename "$f")"
          if [ ! -e "$dst" ] || ! cmp -s "$f" "$dst"; then
            echo "Persisting generated key $(basename "$f") -> $dst"
            cp -a "$f" "$dst"
            chmod 600 "$dst" || true
          fi
          ;;
      esac
    done
    chown -R "$(id -u):$(id -g)" "$PERSIST_DIR" || true
  else
    echo "WARNING: $MOUNT_DIR is empty and BAST_DB_PASSWORD not set. First-start will require interactive password."
  fi
else
  echo "DB mount $MOUNT_DIR not empty; skipping init."
fi

# Assicuriamo di nuovo permessi/ownership per sicurezza
chown -R "$(id -u):$(id -g)" "$APP_CLASSES" "$MOUNT_DIR" "$PERSIST_DIR" 2>/dev/null || true
chmod -R u+rwX "$APP_CLASSES" "$MOUNT_DIR" "$PERSIST_DIR" 2>/dev/null || true

# 5) Avvio di Bastillion:
#    - Se il DB esiste (e è cifrato), forniamo la password ripetutamente su stdin usando 'yes'
#      in modo che scanner/Servlet possano leggere la password in qualsiasi momento; questo evita
#      NoSuchElementException causata da letture stdin multiple/non sincronizzate.
#    - Se non esiste DB, avviamo normalmente (l'init è già stato gestito sopra).
update-ca-certificates || true

if [ -f "$DB_FILE" ]; then
  if [ -z "${BAST_DB_PASSWORD:-}" ]; then
    echo "ERROR: Encrypted DB present but BAST_DB_PASSWORD not set. Exiting." >&2
    exit 1
  fi
  echo "Starting Bastillion and feeding DB password on stdin (persistent stream)..."
  # "yes" emette password newline-terminated continuamente; utile per componenti che leggono stdin più volte.
  exec /bin/bash -c "yes \"${BAST_DB_PASSWORD}\" | exec ./startBastillion.sh"
else
  # nessun DB: avvio normale (startBastillion.sh gestirà eventuali prompt interattivi)
  exec ./startBastillion.sh
fi