// Starts the GitHub build every 5 minutes. Runs on Cloudflare's free plan.
// GITHUB_TOKEN is a Worker secret; see README.md for the one permission it needs.
export default {
  async scheduled(_event, env) {
    const res = await fetch(
      `https://api.github.com/repos/${env.REPO}/actions/workflows/build-snapshot.yml/dispatches`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${env.GITHUB_TOKEN}`,
          Accept: "application/vnd.github+json",
          "User-Agent": "nearby-scheduler",
        },
        body: JSON.stringify({ ref: "main" }),
      },
    );
    // Throwing marks the run as failed in the Cloudflare dashboard.
    if (!res.ok) throw new Error(`GitHub answered ${res.status}: ${await res.text()}`);
  },
};
