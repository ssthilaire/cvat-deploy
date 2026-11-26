# Step-by-step: deploy CVAT to a cloud VM

The only file you create or edit is **`.env`** (step 6). `deploy.sh` and
`docker-compose.no-signup.yml` read all their settings from it and need no
changes.

---

## 1. Create the VM

In your cloud provider's console, create a Linux VM:

- **OS:** Ubuntu 24.04 LTS (or 22.04)
- **Size:** at least 4 vCPUs and 8 GB RAM (16 GB is more comfortable)
- **Boot disk:** about 50 GB
- **Data disk (recommended, see step 5):** a second disk for CVAT's data.
  Size it for all the images you will upload, with room to spare for exports
  (about twice the size of your dataset is a safe start). Most providers let
  you grow it later. Make sure it is **not** set to be deleted with the VM.
- **Public IP:** a static one, sometimes called "reserved" or "elastic" IP,
  so it doesn't change when the VM restarts

Not using a data disk? Make the boot disk big enough for all your images
plus about 30 GB, and skip step 5.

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
git clone https://github.com/ssthilaire/cvat-deploy.git
cd cvat-deploy
```

Check Docker works without `sudo`: `docker compose version`.

## 5. Put CVAT's data on the data disk (recommended)

Do this **before the first `./deploy.sh`**. Docker will then keep all of
CVAT's data (annotations, accounts, uploaded images) on the data disk, so it
survives even if the VM itself is deleted or replaced. Already deployed? See
[Moving an existing install to a data disk](#moving-an-existing-install-to-a-data-disk).

**a. Find the data disk**

```bash
lsblk -o NAME,SIZE,TYPE,MOUNTPOINTS
```

Look for a `disk` with the size you chose, no partitions under it, and no
mount point, e.g. `sdb` or `nvme1n1`. The boot disk is the one with `/`
mounted on it: don't touch that one.

**b. Format it** (first time only: this erases the disk)

```bash
DISK=/dev/sdb                     # ← the name you found in step a
sudo mkfs.ext4 -L cvat-data "$DISK"
```

If it warns that the disk already contains a file system, answer `N` and
double-check you picked the right disk.

**c. Mount it, now and on every boot**

```bash
sudo mkdir -p /mnt/cvat-data
echo 'LABEL=cvat-data /mnt/cvat-data ext4 defaults,nofail 0 2' | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo mount /mnt/cvat-data
df -h /mnt/cvat-data              # should show the data disk's size
```

**d. Tell Docker to store its data there**

```bash
sudo systemctl stop docker docker.socket

# Docker's storage location
echo '{ "data-root": "/mnt/cvat-data/docker" }' | sudo tee /etc/docker/daemon.json

# Safety: never start Docker without the data disk. Otherwise a missing disk
# would make CVAT start empty and write new data to the boot disk.
sudo mkdir -p /etc/systemd/system/docker.service.d
printf '[Unit]\nRequiresMountsFor=/mnt/cvat-data\n' | sudo tee /etc/systemd/system/docker.service.d/require-data-disk.conf

sudo systemctl daemon-reload
sudo systemctl start docker
docker info --format '{{.DockerRootDir}}'    # must print /mnt/cvat-data/docker
```

If `/etc/docker/daemon.json` already existed, add the `"data-root"` line to
it instead of replacing it.

Docker may still keep downloaded *images* on the boot disk
(`/var/lib/containerd`). That's fine: they can be re-downloaded at any time.
CVAT's data is in Docker *volumes*, which now live on the data disk.

## 6. Create `.env`  ← the one file you edit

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

Keep a copy of your `.env` somewhere safe, such as a password manager: it
lives on the boot disk, not the data disk.

## 7. Run the deploy script

```bash
./deploy.sh
```

It takes a few minutes the first time: it downloads CVAT, pulls the Docker
images, starts everything, and creates the admin account. It finishes with
"CVAT is running at https://…".

## 8. Check it works

1. Open `https://cvat.yourdomain.com` in a browser and log in as the admin.
   If you get a certificate warning, wait a minute and reload: the
   certificate is issued on first start.
2. Confirm sign-up is blocked. This should print **403**:
   ```bash
   curl -s -o /dev/null -w '%{http_code}\n' -X POST https://cvat.yourdomain.com/api/auth/register
   ```
3. If you did step 5, confirm the data is on the data disk. This should print
   a path starting with `/mnt/cvat-data/docker/volumes/`:
   ```bash
   docker volume inspect cvat_cvat_db --format '{{.Mountpoint}}'
   ```

## 9. Create the labellers' accounts

For each labeller:

1. Go to `https://cvat.yourdomain.com/admin` → **Users** → **Add user**.
2. Enter a username and password → **Save**.
3. On the next page, under **Groups**, select **`worker`** (they will only see
   jobs you assign to them). Leave **Staff status** and **Superuser status**
   unticked → **Save**.
4. Send them the site address, username and password.

## 10. Set up backups

All annotations, accounts and uploaded images are in Docker volumes: on the
data disk if you did step 5, otherwise on the boot disk. In your cloud
console, turn on scheduled **snapshots of that disk** (daily is a good
default).

---

## Later: upgrading CVAT

1. Take a snapshot of the data disk (or the boot disk, without step 5).
2. Change `CVAT_VERSION` in `.env` to the new release tag.
3. Run `./deploy.sh` again. The admin account and all data are kept.

## Later: replacing the VM

With a data disk, you can move CVAT to a new VM (bigger size, new OS, or a
broken VM) without losing anything:

1. On the old VM, stop Docker: `sudo systemctl stop docker docker.socket`.
2. In the cloud console, detach the data disk from the old VM and attach it
   to the new one.
3. On the new VM, do steps 4 and 5, but **skip step 5b**: formatting would
   erase your data.
4. Copy your saved `.env` into the `cvat-deploy` folder and run `./deploy.sh`.
   Use the same `CVAT_VERSION` as before, or a newer one.
5. If the new VM has a different public IP, update the DNS record (step 3).

## Moving an existing install to a data disk

If CVAT is already running with its data on the boot disk:

1. Take a snapshot of the boot disk.
2. Create and attach the data disk, then do steps 5a, 5b and 5c.
3. Stop Docker and copy its data across:
   ```bash
   sudo systemctl stop docker docker.socket
   sudo rsync -aHAX /var/lib/docker/ /mnt/cvat-data/docker/
   ```
4. Do step 5d. Docker restarts CVAT by itself.
5. Check with step 8 that CVAT works and your data is there. Only then free
   the space on the boot disk with `sudo rm -rf /var/lib/docker`.

## Troubleshooting

| Problem | Check |
|---|---|
| Site doesn't load at all | DNS points to the VM (`nslookup`), ports 80/443 open, `CVAT_HOST` matches the domain exactly |
| Certificate warning that doesn't go away | Same as above, then: `docker logs traefik 2>&1 \| grep -i acme` |
| `deploy.sh` says the server didn't become ready | `docker logs cvat_server` |
| "Windows line endings" error | The `.env` was edited on Windows: `sed -i 's/\r$//' .env` |
| `permission denied` running `docker` | You skipped logging out and back in after step 4 |
| Docker won't start after a reboot | The data disk isn't mounted: check `df -h /mnt/cvat-data`, that the disk is attached, then `sudo mount /mnt/cvat-data && sudo systemctl start docker` |
