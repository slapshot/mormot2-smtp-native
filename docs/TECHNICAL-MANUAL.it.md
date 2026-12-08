# Manuale tecnico — candidato di sviluppo

Compilare il componente dai sorgenti aggiungendo src alle unit search path. Fissare i commit del componente e di mORMot2. Consultare [architettura](architecture.md), [API](api.md), [contratti](contracts.md) e [test](testing.md).

Autorizzare l'endpoint nel chiamante, creare un canale e un TSmtpClient nuovi per ogni operazione, impostare opzioni e messaggio, interpretare il risultato tipizzato e liberare il client. Non ritentare automaticamente un esito incerto. Non inserire credenziali in argv, sorgenti o diagnostica. Il probe sintetico in labs/smtp-01/main.pas mostra l'inizializzazione e il cleanup.

Il consumer indipendente ha superato il gate sintetico; vedere [evidenze](evidence-SMTP-01C.md). La qualificazione su relay reale rimane aperta. Nessun supporto multipiattaforma è ancora qualificato.
