# Tesla Miles

Records your Tesla's mileage and location automatically through Tesla's official Fleet API. The dashboard
at http://localhost:8080 shows daily, monthly and yearly miles, where the car is now (place name and street
address), and each drive with its start and end places, route and distance. Everything can be exported as CSV.

## How it works

- Every 5 minutes it checks your vehicle list. That call never wakes the car.
- While a car is awake, every check reads its odometer, gear and GPS position, so a drive is noticed within
  5 minutes and gets a route point about every 5 minutes.
- Being read keeps a car awake, so once it has sat parked for 15 minutes the app pauses reads for 21 minutes
  to let it sleep. If it's still awake after the pause (Sentry Mode, climate keeping, charging), reads resume
  and the cycle repeats. A drive that starts during a pause is noticed when the pause ends.
- The odometer is cumulative. If this PC is off for a while, no miles are lost: they show up on the next
  reading, credited to the day that reading was taken.
- Drives are detected from the readings. A drive the app only saw before and after (too short to catch
  in gear, or made while the app was down) still shows up with the correct miles and start/end places,
  but its time is shown as a range.
- Home and Work are learned automatically. Tesla doesn't share the car's saved Home and Work addresses, but
  the first time you navigate to either one, the app saves it under that name. Home is also guessed from
  where the car is parked at 3 a.m. on most nights (once it has seen at least 3 nights). A place you named
  yourself always wins. If a learned place is wrong, delete it and name the right spot yourself.
- If the car's navigation has a route set while driving, the drive also records where it was navigating to
  (the destination's name and position), even if you stopped somewhere else.
- Each place the car parks is turned into a street address, plus a name for businesses and landmarks, using
  OpenStreetMap's free Nominatim service. Each spot is looked up once and cached, at most one request every
  1.5 seconds. Only coordinates are sent. Set `geocoding.enabled=false` to turn this off.
- You can name places yourself (e.g. "Home", "Work") with **Name this place** on the dashboard, or add, edit and
  delete them in **Named places** (a place you add is found on the map from its address). Any position
  within a named place's radius (150 m unless you change it) uses your name. You can also give it an address, for places where the map's
  address is wrong. When you navigate to one of your places by its name, you are at it anywhere within 500 m,
  e.g. in a big parking lot.
- A drive that starts where the previous one ended starts from the place that one arrived at, so the trip back
  from a navigation destination keeps its name.
- A stop shorter than the 5-minute poll is never seen in Park, so a drive also ends where it comes back into
  one of your named places (e.g. going home for forgotten keys), and the next drive starts there.
- Data stays on this machine: readings, places and the Tesla sign-in in the local MongoDB database
  `tesla-miles`, and the app's key pair in `data/` (in production, `/srv/deploy/tesla-tracker/data/`). The location history is sensitive, so the dashboard only
  listens on localhost, and MongoDB should too (its default).

## MongoDB

The app keeps its data in MongoDB, in the `tesla-miles` database on `localhost`. MongoDB must be running before
the app starts. The simplest way is the Docker container defined in `docker-compose.yml`, used only by this app:

1. Choose the port. Copy `.env.example` to `.env` and set `MONGODB_PORT` (27017 if you leave it out). Both Docker
   and the app read this one file, so they always agree. Pick another port if 27017 is taken, for example by a
   MongoDB installed directly on this computer.
2. Create and start the container from the project folder:

   ```powershell
   docker compose up -d
   ```

   It restarts whenever Docker Desktop starts, so turn on Docker Desktop's "Start when you sign in". The data
   is kept in the `tesla-miles-mongo` Docker volume, so `docker compose down` or recreating the container (for
   example to change the port) keeps it. Only `docker volume rm tesla-miles-mongo` deletes it.

Without Compose, the same container is (with your port in place of 27018):

```powershell
docker run -d --name tesla-miles-mongodb --restart unless-stopped -p 127.0.0.1:27018:27017 -v tesla-miles-mongo:/data/db mongo:8.0
```

Then put the same port in `.env` as `MONGODB_PORT=27018`. You can also set `MONGODB_PORT` in
`config/application.properties` or as an environment variable; an environment variable wins over both. The container
is only reachable from this computer and has no password, like the dashboard.

On the production server, the app and its own MongoDB run together in Docker instead; see
[Run it in production](#run-it-in-production-linux-server-docker). There MongoDB isn't published on any port.

A MongoDB installed directly on Windows works too: start its **MongoDB** service and leave `MONGODB_PORT` at 27017.

Earlier versions kept the data in an H2 database file, `data/tesla-tracking.mv.db`. The first time this version
starts, it copies everything from that file into MongoDB, including the Tesla sign-in, then renames the file to
`tesla-tracking.mv.db.migrated` and never reads it again. Once you're happy with the result you can delete it.
Stop the old version first: the import can't read the file while another program has it open.

## One-time setup

Tesla makes every Fleet API app, including personal ones, register and publish a public key.
The dashboard walks you through these steps and tracks which ones are done.

1. **Host the public key.** This repo publishes it with GitHub Pages from the `docs/` folder at
   https://tesla.schoolforjews.com/.well-known/appspecific/com.tesla.3p.public-key.pem
   - The key in `docs/` must match `data/com.tesla.3p.public-key.pem`, which the app generates on first start.
     If `data/` is ever lost, copy the new key into `docs/` and push.
   - GitHub: Settings → Pages → Deploy from a branch → `main` / `docs`, custom domain `tesla.schoolforjews.com`,
     Enforce HTTPS.
   - DNS (Domain.com): `CNAME` record `tesla` → `joshuabglickman.github.io`.
2. **Create a Tesla developer app** at https://developer.tesla.com:
   - Allowed origin: `https://tesla.schoolforjews.com`
   - Allowed redirect URI: `http://localhost:8081/auth/callback` (this PC uses port 8081; see `config/application.properties`)
   - Scopes: Vehicle Information and Vehicle Location
   - Tesla bills Fleet API usage and asks for a payment method. Personal use like this generally stays within the
     monthly credit, but check their current pricing.
3. Copy `config/application.properties.example` to `config/application.properties` and fill in the Client ID
   and Client Secret. Outside North America, also set the EU base URL shown in the file.
4. Restart the app. In the dashboard, enter `tesla.schoolforjews.com` and click **Register**, then **Connect Tesla**.

## Exports

- **Drives CSV**: one row per drive starting with its local date and time (the middle of the range for drives
  whose exact time isn't known), miles, and where it went from and to as "name, address"; then exact start/end time, miles, and start/end place name, address and coordinates, and the navigation destination if one was set
  (useful as a mileage log)
- **Daily CSV**: miles per day
- **Readings CSV**: every raw reading (odometer, gear, latitude, longitude, speed)

## Backup and restore

The **Backup** section of the dashboard downloads everything recorded (vehicles, every reading, named places and
looked-up addresses) as one JSON file, which works whatever database is behind it. (MongoDB's own `mongodump` and
`mongorestore` work too.) **Restore from backup** replaces all of that with a backup file's contents,
for example to move to a new computer or undo a mistake. The file is checked first, so a wrong or damaged file
changes nothing. The Tesla sign-in isn't in the backup (it's a secret, and Tesla's refresh tokens are single use),
so after restoring on a new computer, click **Connect Tesla** again. MongoDB on a single computer can't replace everything
in one step, so if MongoDB itself fails during a restore, restore the same file again to finish.

## Run it in production (Linux server, Docker)

Production runs on the Linux server in Docker (`compose.prod.yaml`) at http://localhost:8081. That address is
only reachable from the server itself, because the dashboard has no login.

Everything belongs to the shared `deploy` system user and lives in `/srv/deploy/tesla-tracker`, not in anyone's home
folder, so removing a login account doesn't touch it:

| Path | What |
|---|---|
| `/srv/deploy/tesla-tracker/config/application.properties` | Tesla Client ID and Secret |
| `/srv/deploy/tesla-tracker/data/` | The app's key pair (back this up) |
| `/srv/deploy/tesla-tracker/backups/` | Old MongoDB backups, from before they moved to the ops repo |
| Docker volume `tesla-tracker-prod_mongo-data` | The MongoDB database: readings, places, Tesla sign-in |
| `/srv/deploy/tesla-tracker/checkout/` | Clone that deploys run from |

The app has its own MongoDB container (`mongo` in `compose.prod.yaml`). It isn't published on any port: only the
app reaches it, as `mongo:27017` on this project's own Docker network, so it can't clash with other apps' MongoDB
containers on the server. The first start after the switch from H2 imports `data/tesla-tracking.mv.db` into it,
Tesla sign-in included, and renames the file to `tesla-tracking.mv.db.migrated`.

Every commit pushed to `main` is deployed automatically. A systemd timer runs `deploy/auto-deploy.sh` as
`tesla-tracker` every minute. When `origin/main` has a new commit, it waits for that commit's image and
restarts the container with it. If the build fails, the previous version keeps running.

GitHub Actions builds the image (with the tests) once per commit on `main` (`.github/workflows/images.yml`) and keeps
it on `ghcr.io`, public like this repo. Both servers, Baltimore and Bangor, run that one (`deploy/images.sh`) instead of building
their own. The image holds only the app; the keys, settings and data stay on the servers. If GitHub can't build, build on each server instead:
`docker build -t tesla-tracker:prod .`, then start it. The next image from GitHub replaces it.

One-time setup on the server:

```bash
sudo deploy/install.sh /path/to/old/data   # or with no path to start with a new key pair
```

1. Pass a folder holding the old key pair (`com.tesla.3p.public-key.pem` and `private-key.pem`) so prod keeps the
   key Tesla already knows. If the folder also has an old H2 database (`tesla-tracking.mv.db`), it's copied too and
   imported into MongoDB on first start. Otherwise restore your data afterwards with **Restore from backup** on the
   dashboard. Without the old key pair, the app makes a new one, so copy the new public key into `docs/`, push, and
   click **Register** again.
2. Put the Tesla Client ID and Secret in `/srv/deploy/tesla-tracker/config/application.properties`
   (`sudo -u deploy nano /srv/deploy/tesla-tracker/config/application.properties`), then
   `docker restart tesla-tracker-prod-app-1`.
3. Stop any other copy (`.\install-autostart.ps1 -Uninstall` on Windows). Two copies using the same Tesla
   sign-in would interfere with each other's tokens.

Day to day:

```bash
journalctl -u tesla-tracker-deploy -f                       # deploy log
sudo systemctl start tesla-tracker-deploy                   # check for a new commit now
sudo -u deploy /srv/deploy/tesla-tracker/checkout/deploy/auto-deploy.sh --force   # redeploy
docker logs -f tesla-tracker-prod-app-1                     # app log
docker exec -it tesla-tracker-prod-mongo-1 mongosh tesla-miles                   # MongoDB shell
```

Production's database is included in the nightly backups of the shared MongoDB (`backup` in the
ops repo), kept 30 days on both servers. To back up now or restore one, see the README there.

They hold the location history and the Tesla sign-in, so copy them off the server somewhere safe, encrypted.
Removing the `tesla-tracker-prod_mongo-data` volume deletes the database.

To roll back, push a revert to `main`; it deploys like any other commit.

## Run it on Windows

```powershell
.\install-autostart.ps1          # build, start now, and start at every Windows sign-in
.\install-autostart.ps1 -Uninstall
```

To run it by hand instead: `mvn spring-boot:run`, or `java -jar target/tesla-tracking.jar`.

Tests that need MongoDB use `localhost:27017` (or `-Dmongo.test.uri=...`) with a separate `tesla-miles-test`
database, and are skipped when no MongoDB is running.

## Settings

All of these go in `config/application.properties`:

| Property | Default | Meaning |
|---|---|---|
| `tesla.poll-interval` | `PT5M` | How often to check the vehicle list |
| `tesla.idle-before-sleep-pause` | `PT15M` | How long the car sits parked and awake before reads pause |
| `tesla.sleep-pause` | `PT21M` | How long reads pause to let the car fall asleep |
| `server.port` | `8080` | Dashboard port. If you change it, also update the redirect URI here and at Tesla |
