# API — candidate

Use units mormot.ext.smtp.client, mormot.ext.smtp.channel, mormot.ext.smtp.channel.mormot, mormot.ext.smtp.mime and mormot.ext.smtp.session.

TSmtpClient.Create takes an ISmtpChannel reference. A fresh client is required for every Probe, CheckAuthentication or Send. Free the client after the call. The interface is retained by the client.

TSmtpOptions contains Host, Port, TlsMode, CaFile, EhloName, Auth, UserName, Password, BudgetMs and optional Deadline. Supported TLS modes are tlsImplicit and tlsStartRequired. Auth choices: authNone, authPlain, authLogin, authAuto.

TSmtpMessage carries Sender, SenderName, Recipient, MessageId, Subject, Text, Html, DateUtc and Attachments. MIME input limit 10 MiB, wire limit 16 MiB, at most eight attachments. Each attachment has FileName and Content. Conservative ASCII mailbox validation applies.

Send returns TSmtpAttempt (Outcome, Phase, ReplyCode, Io). Probe and CheckAuthentication return TSmtpProbeResult; neither establishes message acceptance. Use explicit endpoint approval and a fresh channel. Default TMormotSmtpChannel construction is for loopback fixtures, not a production relay. See [contracts](contracts.md).
