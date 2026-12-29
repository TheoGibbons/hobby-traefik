# Staying current playbook

Use this file as the contract for keeping a project updated after active work on it
stops. It is specific enough to hand to an LLM together with the target repository.

Projects fall behind because an update normally happens only when someone is working
on them. After a year the updates arrive all at once, and nobody has the time. So here
every update is a small commit that tests and deploys itself, and something complains
when that stops.

## Who does what

| Part | Job |
|---|---|
| [Renovate](https://docs.renovatebot.com/) | Puts updates on a branch, and merges the low-risk ones once CI passes |
| [renovate-preset.json](renovate-preset.json) | The policy, shared by every project. Change it here, once |
| Dependabot alerts | Tell Renovate which updates are security fixes. Dependabot's own pull requests stay off |
| The project's CI | Decides whether an update is safe. Auto-merge is only as good as this |
| server-health | Notices when a project is out of date anyway, whatever the reason |

## The policy

| Update | What happens |
|---|---|
| Minor, patch and image digest | One commit in the first three days of the month, merged when CI passes |
| Lock file refresh, for indirect dependencies | The same, in its own commit |
| Security fix | Straight away; merged when CI passes. A pull request if it is a major version |
| Major version | Listed on the Dependency Dashboard until a person ticks it |
| Minor version of Python, Traefik or anything before 1.0 | The same |
| Minor version of MySQL, MariaDB or Redis | The same, because it can change the stored data for good |

**A pull request means something needs you.** Everything else merges without one. You
get one only when CI fails on an update, or when a security fix is too big to merge by
itself. The Dependency Dashboard is an issue Renovate keeps in each repository; it can
be ignored until server-health says a version has reached its end of life.

- **Package releases wait 7 days**, because most malicious releases are caught sooner.
  Security fixes do not wait. Image digests do not either: popular tags are republished
  so often that they would never be old enough.
- **Images are pinned by digest.** `node:24-alpine` alone changes without a commit, so
  an idle project never picks it up. Pinned, a new base image is a commit, and a commit
  deploys.
- **No CI, no auto-merge.** Renovate merges only after a status check has passed. A
  repository without one gets a pull request that waits for a person.
- **Small database updates merge too**, and restart the database for a few seconds. Use an
  `-alpine` tag, or name the Debian release: `postgres:17-trixie`, not `postgres:17`. The
  bare tag moves to a new Debian release one day, which sorts text differently and can
  corrupt indexes without an error.
- **A database major version needs a dump and restore**, not only a new tag. The new
  version refuses to start on the old version's files.

## Add it to a project

1. Turn on Dependabot alerts:

   ```bash
   gh api -X PUT 'repos/{owner}/{repo}/vulnerability-alerts'
   ```

2. Add a CI job that starts the real image and requests its health URL. Tests alone
   miss a broken base image or a missing file in the Dockerfile. Run it on Renovate's
   branches, which have no pull request, and make `deploy` need it:

   ```yaml
   on:
     push:
       branches: [main, 'renovate/**']
     pull_request:
       branches: [main]

   jobs:
     image:
       runs-on: ubuntu-latest
       timeout-minutes: 10
       steps:
         - uses: actions/checkout@v7
         # --wait fails unless every service turns healthy.
         - run: docker compose up -d --build --wait --wait-timeout 120
         - run: curl -fsS http://127.0.0.1:<port>/healthz
         - if: failure()
           run: docker compose ps -a && docker compose logs --no-color

     deploy:
       needs: [test, image]
       if: github.ref == 'refs/heads/main'
   ```

   Secrets marked `${VAR:?...}` need throwaway values in that job. Never give it real
   ones. Run the project's tests in a `test` job beside it.

   Put `concurrency` on the `deploy` job, not on the whole workflow, or a check on a
   branch can cancel a deploy that is waiting. In the deploy command, take the server's
   lock and keep the connection open while waiting for it. Renovate can update many
   projects on the same day, and the server is too small for several builds at once:

   ```bash
   ssh ... -o ServerAliveInterval=30 "$EC2_USER@$EC2_HOST" \
     'cd "$HOME/projects/<name>" && flock -w 1800 /tmp/hobby-deploy.lock bash ./scripts/deploy.sh'
   ```

3. Add `renovate.json`:

   ```json
   {
     "$schema": "https://docs.renovatebot.com/renovate-schema.json",
     "extends": ["github>TheoGibbons/hobby-traefik:renovate-preset"]
   }
   ```

   If the repository also ships something CI cannot really test, such as an Android or
   Windows app, hold those updates for a person. `remote-desktop`, `translator` and
   `mysql-browser` do this:

   ```json
   "packageRules": [
     {
       "matchFileNames": ["android/**"],
       "groupName": "Android app",
       "automerge": false,
       "dependencyDashboardApproval": true
     }
   ]
   ```

   If work happens on another branch and `main` moves only at a release, add
   `"baseBranchPatterns": ["develop"]`, or updates merged to `main` pull the two apart.
   Renovate still reads `renovate.json` from `main`. `cacheline` does this. Its CI is also
   long and billed, so a cheaper workflow checks Renovate's branches.

4. Give the [Renovate app](https://github.com/apps/renovate) access to the repository.
   Choose **Only select repositories**: the app can write to what it can see, and a push
   to `main` deploys.

   If Vercel builds the project, also stop it building Renovate's branches, in
   `vercel.json`: `"git": {"deploymentEnabled": {"renovate/**": false}}`.

5. Watch the first merge. It pins every image, so it redeploys everything.

## Prefer built-ins

The cheapest dependency to update is the one that is not there. Before adding one:

- Use the platform where it does the job: `fetch`, `node:test`, `node:sqlite`,
  `crypto.randomUUID()` and `--env-file` in Node; the standard library in Python.
- A few lines you own beat a package for a few lines of work. The exceptions are
  cryptography, authentication and parsing untrusted input: use a maintained library.
- Otherwise say in the commit message why it is worth carrying, and check that it had a
  release in the last year.

This is for new code. Do not rewrite a working project to remove packages.

`url-short` and `measure-the-baby` run on Node with no npm dependencies at all.

## What still needs a person

- **Major versions**, when server-health warns that one is near its end of life. Tick it
  on the Dependency Dashboard, or hand the whole list to an LLM a few times a year.
- **docker-rollout**, pinned with a checksum in `scripts/install-docker-rollout.sh`. Its
  new code should be read first, so Renovate leaves it alone.
- **The server's Ubuntu release.** Security updates install themselves, and server-health
  checks that they do. Moving to the next release is manual.
- **Projects nobody uses.** Once a year, decide for each: keep it, make it static, or
  [remove it](playbook-traefik-integration.md#removing-an-application).

## Verification checklist

- The Dependency Dashboard issue Renovate opens in the repository lists the Dockerfile,
  Compose files, workflows and package files.
- A `renovate/**` branch runs the `test` and `image` jobs and skips `deploy`.
- Breaking the Dockerfile on a branch makes `image` fail.
- After an auto-merge, the deploy workflow runs and the site is on the new commit.
- server-health's detailed response shows no `freshness:` warning for the project.
