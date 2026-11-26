# Step-by-step: deploy CVAT to a cloud VM

The only file you create or edit is **`.env`** (step 5). `deploy.sh` and
`docker-compose.no-signup.yml` read all their settings from it and need no
changes.

---

## 1. Create the VM

In your cloud provider's console, create a Linux VM:

- **OS:** Ubuntu 24.04 LTS (or 22.04)
- **Size:** at least 4 vCPUs and 8 GB RAM (16 GB is more comfortable)
- **Disk:** enough for all the images you will upload, plus about 30 GB
- **Public IP:** a static one, sometimes called "reserved" or "elastic" IP,
  so it doesn't change when the VM restarts

## 2. Open the firewall

In the VM's firewall or security group, allow **inbound** traffic on these
ports only:

| Port | Why |
|---|---|
| 22 | SSH, so you can log in (limit it to your own IP if you can) |
| 80 | Needed for the HTTPS certificate and to redirect to HTTPS |
| 443 | HTTPS, the CVAT website |

## 3. Point your domain at the VM

At your DNS provider, add an **A record**, e.g. `cvat.yourdomain.com` →
the VM's public IP.

Check that it works before continuing (it can take a few minutes):

```bash
nslookup cvat.yourdomain.com     # should show the VM's IP
```

## 4. Install Docker and get the files

SSH into the VM, then:

```bash
# Docker Engine + the Compose plugin
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER
exit                              # log out, then SSH back in for the group to apply

# git (usually already installed on Ubuntu)
sudo apt-get install -y git

# the deployment files (deploy.sh downloads CVAT itself later)
git clone --single-branch -b cloud-deploy https://github.com/ssthilaire/cvat.git cvat-deploy
cd cvat-deploy
```

Check Docker works without `sudo`: `docker compose version`.

## 5. Create `.env`  ← the one file you edit

```bash
cp .env.example .env
chmod 600 .env                    # only you can read it: it holds the admin password
nano .env
```

Set every value:

| Setting | What to put | Example |
|---|---|---|
| `CVAT_VERSION` | Latest release tag from https://github.com/cvat-ai/cvat/releases. **Not** `dev`. | `v2.74.0` |
| `CVAT_HOST` | Your domain from step 3. Domain only: no `https://`, no trailing `/`. | `cvat.yourdomain.com` |
| `ACME_EMAIL` | Your email, for certificate expiry notices from Let's Encrypt | `you@yourdomain.com` |
| `CVAT_ADMIN_USERNAME` | Login name for the admin account | `admin` |
| `CVAT_ADMIN_EMAIL` | Admin's email | `you@yourdomain.com` |
| `CVAT_ADMIN_PASSWORD` | A long random password, at least 12 characters | output of `openssl rand -base64 24` |

Write values without quotes. Save and exit (`Ctrl+O`, `Enter`, `Ctrl+X`).

## 6. Run the deploy script

```bash
./deploy.sh
```

It takes a few minutes the first time: it downloads CVAT, pulls the Docker
images, starts everything, and creates the admin account. It finishes with
"CVAT is running at https://…".

## 7. Check it works

1. Open `https://cvat.yourdomain.com` in a browser and log in as the admin.
   If you get a certificate warning, wait a minute and reload: the
   certificate is issued on first start.
2. Confirm sign-up is blocked. This should print **403**:
   ```bash
   curl -s -o /dev/null -w '%{http_code}\n' -X POST https://cvat.yourdomain.com/api/auth/register
   ```

## 8. Create the labellers' accounts

For each labeller:

1. Go to `https://cvat.yourdomain.com/admin` → **Users** → **Add user**.
2. Enter a username and password → **Save**.
3. On the next page, under **Groups**, select **`worker`** (they will only see
   jobs you assign to them). Leave **Staff status** and **Superuser status**
   unticked → **Save**.
4. Send them the site address, username and password.

## 9. Set up backups

All annotations, accounts and uploaded images are in Docker volumes on the
VM's disk. Turn on scheduled **disk snapshots** in your cloud console (daily
is a good default).

---

## Later: upgrading CVAT

1. Take a disk snapshot.
2. Change `CVAT_VERSION` in `.env` to the new release tag.
3. Run `./deploy.sh` again. The admin account and all data are kept.

## Troubleshooting

| Problem | Check |
|---|---|
| Site doesn't load at all | DNS points to the VM (`nslookup`), ports 80/443 open, `CVAT_HOST` matches the domain exactly |
| Certificate warning that doesn't go away | Same as above, then: `docker logs traefik 2>&1 \| grep -i acme` |
| `deploy.sh` says the server didn't become ready | `docker logs cvat_server` |
| "Windows line endings" error | The `.env` was edited on Windows: `sed -i 's/\r$//' .env` |
| `permission denied` running `docker` | You skipped logging out and back in after step 4 |
