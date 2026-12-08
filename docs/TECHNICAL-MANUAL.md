# Technical manual — development candidate

Read [architecture](architecture.md), [API](api.md), [contracts](contracts.md), [compatibility](compatibility.md) and [testing](testing.md). The component is compiled from source by the consumer using the src directory as a unit search path. Pin the component and the official framework revisions. No database or application configuration is required.

Create and approve an endpoint outside the component, construct a new channel and TSmtpClient for one operation, set the options and message, interpret the structured outcome, then free the client. Never retry an uncertain send automatically. Keep credentials out of argv, source, and diagnostics. See the synthetic delivery probe in labs/smtp-01/main.pas for concrete field initialization and cleanup.

The independent consumer example has passed its synthetic gate; see [consumer evidence](evidence-SMTP-01C.md). Real relay qualification remains open.
