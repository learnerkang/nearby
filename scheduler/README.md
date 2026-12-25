# Scheduler

Starts the event build every 5 minutes, because GitHub's own scheduler is too
unreliable for that. It does nothing else and holds no event data.

On Windows, `powershell -ExecutionPolicy Bypass -File setup.ps1` walks through all of
this. By hand, with a free Cloudflare account:

1. On GitHub, create a **fine-grained** personal access token limited to the
   `nearby` repository, with one permission: **Actions: Read and write**.
2. Open **Workers & Pages** in the Cloudflare dashboard once. That creates the
   `workers.dev` subdomain, and `deploy` cannot set the timer without it.
3. In this folder:

   ```bash
   npx wrangler login
   npx wrangler secret put GITHUB_TOKEN   # paste the token when asked
   npx wrangler deploy
   ```

Never commit the token. When it expires, make a new one and repeat
`secret put`; until then `backup-schedule.yml` keeps slower updates going.
