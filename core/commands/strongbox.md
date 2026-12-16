---
description: Start the local Strongbox secrets vault UI (idempotent - safe to run repeatedly)
---

Start the Strongbox management UI, a local Pode-based web server for the personal secrets
vault from `github.com/jpol34/strongbox`. The clone location varies by machine — check, in
order, `~/projects/local-admin/strongbox`, `~/projects/strongbox`, then fall back to locating
`ui/Start-StrongboxUi.ps1` under any Strongbox checkout on this machine. Ask once and remember
the answer for this machine if none of those resolve.

Run:

```powershell
Start-Process pwsh -ArgumentList '-NoProfile','-File','<strongbox-clone>\ui\Start-StrongboxUi.ps1' -WindowStyle Hidden
```

The script auto-detects whether a trusted HTTPS cert exists for `strongbox.local`
(`ui\New-StrongboxCert.ps1` creates one, one-time per machine) and serves HTTPS on port 443 if
so, else plain HTTP on port 80 - both bind loopback-only. Confirm it's actually listening
(`Get-NetTCPConnection -LocalPort 443,80 -State Listen | Where-Object LocalAddress -eq '127.0.0.1'`)
before reporting success - `Start-Process` returns immediately and the Pode server takes a couple
seconds to bind.

The script itself is idempotent: if a server is already running on its port it detects this,
reports what's holding the port, and exits cleanly without starting a duplicate or restarting
the existing one. Don't add your own pre-check or duplicate-prevention logic here - the script
already handles it. Never kill whatever's on the port without the user's explicit say-so. Port 80
in particular is a common conflict point (IIS, Docker, other local dev servers) - if something
else already holds it, report that plainly rather than assuming it's a stale Strongbox instance.

Once confirmed running, report back:
- The URL, exactly as printed in the script's own startup output (either
  `https://strongbox.local` or `http://strongbox.local`, with `127.0.0.1` as the fallback) - don't
  guess or hardcode which scheme applies, since it depends on whether a cert exists on this machine.
- That the bearer token is only shown in the server's own console output on first-ever launch,
  and is otherwise remembered by the browser (`localStorage`) after first use - do not print the
  live token value into the chat yourself on routine starts.
- Nothing else. Don't auto-open a browser tab.
