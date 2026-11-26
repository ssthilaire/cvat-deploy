# CVAT cloud deployment

Runs CVAT on a single Linux VM with HTTPS, **public sign-up disabled**, and an
admin account that creates the labellers' accounts.

**First time? Follow [SETUP.md](SETUP.md)** for a step-by-step walkthrough.

| File | Purpose |
|---|---|
| `deploy.sh` | Clones CVAT at the release in `.env`, starts it, creates the admin account |
| `docker-compose.no-signup.yml` | Traefik rule that answers 403 to `/api/auth/register` |
| `.env.example` | Settings to copy into `.env` (domain, version, admin login) |

## Before you start

- A Linux VM with Docker Engine, the Docker Compose plugin and git installed.
- A domain name whose DNS A record points to the VM's public IP.
- Firewall: allow inbound 22 (SSH), 80 and 443 only.

## Deploy

```bash
git clone https://github.com/ssthilaire/cvat-deploy.git
cd cvat-deploy
cp .env.example .env
nano .env                 # set CVAT_HOST, ACME_EMAIL, CVAT_ADMIN_PASSWORD, ...
chmod +x deploy.sh
./deploy.sh
```

Then open `https://<CVAT_HOST>` and log in as the admin.

## Add a labeller

1. Go to `https://<CVAT_HOST>/admin` → **Users** → **Add user**.
2. Enter a username and password, then **Save**.
3. On the next page, add the email and name if you want, and under
   **Groups** choose the role:
   - `worker`: can only work on jobs assigned to them (recommended for labellers)
   - `user`: can also create their own projects and tasks (the default)

   Leave **Staff status** and **Superuser status** unticked.
4. Give them their username and password. They can change the password in
   CVAT after logging in.

To remove access, untick **Active** on the user (keeps their annotations)
rather than deleting the account.

## Upgrade

Change `CVAT_VERSION` in `.env` to a newer release tag and run `./deploy.sh`
again. Back up first (see below).

## Back up

Annotations, users and uploaded images are stored in Docker volumes
(`cvat_cvat_db`, `cvat_cvat_data`, …), not in any image. They are on a
separate data disk if you followed step 5 of [SETUP.md](SETUP.md), otherwise
on the VM's boot disk. Take regular snapshots of that disk from your cloud
provider, or follow
https://docs.cvat.ai/docs/administration/community/advanced/backup_guide/.
