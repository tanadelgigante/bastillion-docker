# Base image: JDK 21 (Eclipse Temurin). Si usa Java completo perché Jetty/Bastillion richiedono JVM.
FROM eclipse-temurin:21-jdk

# Install utilities necessari all'immagine:
# - curl: per scaricare il tar.gz della release
# - tar/gzip: per estrarre l'archivio
# - ca-certificates: per HTTPS
# - bash: entrypoint scripts
# - expect: per l'automazione dell'inizializzazione del DB (solo il primo avvio)
# Tutti i pacchetti sono installati in un singolo RUN per ridurre il numero di layer.
RUN apt-get update && apt-get install -y \
    curl \
    tar \
    gzip \
    ca-certificates \
    bash \
    expect \
    && rm -rf /var/lib/apt/lists/*

# Scarica dinamicamente l'ultima release Bastillion (tar.gz), estrai sotto /opt/bastillion.
# Inoltre: copia (snapshot) della directory WEB-INF/classes sotto /opt/orig_classes.
# Questo snapshot ci permette di ripristinare i class file originali quando l'host monta
# l'intera directory classes (caso in cui la mount su host (./classes) è vuota al primo avvio).
RUN LATEST_URL=$(curl -s https://api.github.com/repos/bastillion-io/Bastillion/releases/latest \
      | grep browser_download_url \
      | grep tar.gz \
      | cut -d '"' -f 4) \
    && echo "Downloading: $LATEST_URL" \
    && curl -L "$LATEST_URL" -o /opt/bastillion.tar.gz \
    && mkdir -p /opt/bastillion \
    # estrai la payload nella destinazione
    && tar -xzf /opt/bastillion.tar.gz -C /opt/bastillion --strip-components=1 \
    # crea snapshot delle classi originali che useremo al primo start se la mount host è vuota
    && mkdir -p /opt/orig_classes \
    && cp -a /opt/bastillion/jetty/bastillion/WEB-INF/classes/. /opt/orig_classes/ || true \
    && rm -f /opt/bastillion.tar.gz

WORKDIR /opt/bastillion

# Espone porte usate: 8443 per HTTPS interno (se usato), 8081 per HTTP connector che abbiamo abilitato.
EXPOSE 8443 8081

# Copia gli script di avvio/inizializzazione. L'entrypoint gestisce:
# - ripristino delle classi originali su mount vuota,
# - persistenza della jceks/keystore,
# - inizializzazione non-interattiva (expect) solo alla prima esecuzione (quando richiesto),
# - modifica start.ini per abilitare il connector HTTP (jetty.http.port) prima dell'avvio.
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
COPY init-db.expect /usr/local/bin/init-db.expect
RUN chmod +x /usr/local/bin/docker-entrypoint.sh /usr/local/bin/init-db.expect

# L'ENTRYPOINT è lo script che prepara l'ambiente e poi esegue lo start.
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]

# CMD di default rimane l'avvio di Bastillion; l'entrypoint decide come invocarlo
# (può alimentare stdin con la password o far partire normalmente).
CMD update-ca-certificates && ./startBastillion.sh
