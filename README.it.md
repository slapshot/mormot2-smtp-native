# mORMot2 SMTP Native

Componente indipendente Object Pascal per la submission ESMTP basato su mORMot2. Candidato estratto, qualifica standalone in attesa. Non è un'estensione ufficiale Synopse.

Un tentativo sincrono isolato, TLS obbligatorio (implicito o STARTTLS), un destinatario ASCII, MIME, parser bounded ed esiti tipizzati. Nessun retry, database, scheduler o policy applicativa. Un 250 finale attesta la presa in carico dal relay, non il recapito finale. Un esito ambiguo non va ritentato automaticamente.

Il chiamante autorizza l'endpoint e possiede la policy di egress. Non condividere client e canale fra thread. Le deadline assolute DNS/TLS/close, le altre piattaforme e le estensioni avanzate non sono ancora qualificate.

Requisiti e comandi di build: [README inglese](README.md). [Manuale italiano](docs/TECHNICAL-MANUAL.it.md), [architettura](docs/architecture.md) e [licenza](LICENSE.md).
