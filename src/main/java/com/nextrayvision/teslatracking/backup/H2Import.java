package com.nextrayvision.teslatracking.backup;

import com.nextrayvision.teslatracking.backup.BackupService.AddressData;
import com.nextrayvision.teslatracking.backup.BackupService.Backup;
import com.nextrayvision.teslatracking.backup.BackupService.PlaceData;
import com.nextrayvision.teslatracking.backup.BackupService.ReadingData;
import com.nextrayvision.teslatracking.backup.BackupService.VehicleData;
import com.nextrayvision.teslatracking.model.TeslaAccount;
import com.nextrayvision.teslatracking.model.TeslaAccountRepository;
import com.nextrayvision.teslatracking.tesla.TeslaProperties;
import jakarta.annotation.PostConstruct;
import org.bson.Document;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.data.mongodb.core.query.Criteria;
import org.springframework.data.mongodb.core.query.Query;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;

/**
 * Moves the data from the H2 database earlier versions used ({@code data/tesla-tracking.mv.db}) into MongoDB,
 * once, when the app starts. This runs before polling starts, so nothing new is recorded halfway through.
 * <p>
 * The import replaces whatever is in MongoDB, so if it fails partway it simply runs again on the next start.
 * When it's done, a marker is saved in MongoDB and the H2 file is renamed to {@code .mv.db.migrated} and kept as
 * a fallback. The marker makes sure the old file is never imported over newer data, even if renaming it failed.
 */
@Component
public class H2Import {

    private static final Logger log = LoggerFactory.getLogger(H2Import.class);
    static final String MARKERS = "migrations";
    static final String MARKER_ID = "h2-import";

    private final Path h2File;
    private final BackupService backups;
    private final TeslaAccountRepository accounts;
    private final MongoTemplate mongo;

    public H2Import(TeslaProperties props, BackupService backups, TeslaAccountRepository accounts, MongoTemplate mongo) {
        this.h2File = Path.of(props.dataDir() == null ? "./data" : props.dataDir(), "tesla-tracking.mv.db");
        this.backups = backups;
        this.accounts = accounts;
        this.mongo = mongo;
    }

    @PostConstruct
    void importIfNeeded() {
        if (!Files.exists(h2File)) {
            return;
        }
        if (mongo.exists(Query.query(Criteria.where("_id").is(MARKER_ID)), MARKERS)) {
            log.warn("{} was already imported into MongoDB; leaving it alone. Delete or rename it to stop this warning.", h2File);
            return;
        }
        log.info("Importing {} into MongoDB...", h2File);
        String url = "jdbc:h2:file:" + h2File.toAbsolutePath().toString().replaceFirst("\\.mv\\.db$", "") + ";IFEXISTS=TRUE";
        Backup data;
        TeslaAccount account;
        try (Connection db = DriverManager.getConnection(url, "sa", "")) {
            data = read(db);
            account = readAccount(db);
        } catch (SQLException e) {
            throw new IllegalStateException("Couldn't read the old H2 database " + h2File
                    + ". If an older copy of this app (or an IDE database window) still has it open, close that and start again.", e);
        }

        var counts = backups.restore(data);
        accounts.deleteAll();
        if (account != null) {
            accounts.save(account);
        }
        mongo.save(new Document("_id", MARKER_ID).append("importedAt", new Date())
                .append("readings", counts.readings()).append("from", h2File.toAbsolutePath().toString()), MARKERS);
        log.info("Imported {} vehicle(s), {} readings, {} named places, {} addresses{} from H2 into MongoDB.",
                counts.vehicles(), counts.readings(), counts.places(), counts.addresses(),
                account != null ? " and the Tesla sign-in" : "");

        Path done = h2File.resolveSibling(h2File.getFileName() + ".migrated");
        try {
            Files.move(h2File, done);
            log.info("Renamed the old database to {}; it's no longer used and can be deleted once you're happy.", done);
        } catch (IOException e) {
            log.warn("Couldn't rename {} ({}). It won't be imported again.", h2File, e.toString());
        }
    }

    static Backup read(Connection db) throws SQLException {
        List<VehicleData> vehicles = new ArrayList<>();
        try (ResultSet r = db.createStatement().executeQuery("SELECT * FROM vehicle")) {
            while (r.next()) {
                vehicles.add(new VehicleData(r.getString("vin"), r.getString("display_name"), r.getString("state"),
                        r.getString("shift_state"), number(r, "odometer_miles"), number(r, "latitude"), number(r, "longitude"),
                        instant(r, "last_seen_at"), instant(r, "last_data_at")));
            }
        }
        List<ReadingData> readings = new ArrayList<>();
        try (ResultSet r = db.createStatement().executeQuery("SELECT * FROM odometer_reading ORDER BY vin, recorded_at")) {
            while (r.next()) {
                readings.add(new ReadingData(r.getString("vin"), instant(r, "recorded_at"), r.getDouble("odometer_miles"),
                        r.getString("shift_state"), number(r, "latitude"), number(r, "longitude"), number(r, "speed_mph"),
                        r.getString("destination_name"), number(r, "destination_latitude"), number(r, "destination_longitude")));
            }
        }
        List<PlaceData> places = new ArrayList<>();
        try (ResultSet r = db.createStatement().executeQuery("SELECT * FROM saved_place ORDER BY id")) {
            while (r.next()) {
                places.add(new PlaceData(r.getString("name"), r.getString("address"), r.getDouble("latitude"),
                        r.getDouble("longitude"), r.getDouble("radius_meters")));
            }
        }
        List<AddressData> addresses = new ArrayList<>();
        try (ResultSet r = db.createStatement().executeQuery("SELECT * FROM geocoded_place")) {
            while (r.next()) {
                addresses.add(new AddressData(r.getString("coord_key"), r.getString("name"), r.getString("address"),
                        instant(r, "resolved_at"), r.getObject("version", Integer.class)));
            }
        }
        return new Backup(BackupService.FORMAT, BackupService.VERSION, Instant.now(), vehicles, readings, places, addresses);
    }

    static TeslaAccount readAccount(Connection db) throws SQLException {
        try (ResultSet r = db.createStatement().executeQuery("SELECT * FROM tesla_account WHERE id = " + TeslaAccount.ID)) {
            if (!r.next()) {
                return null;
            }
            TeslaAccount account = new TeslaAccount();
            account.setAccessToken(r.getString("access_token"));
            account.setRefreshToken(r.getString("refresh_token"));
            account.setExpiresAt(instant(r, "expires_at"));
            account.setFleetApiBaseUrl(r.getString("fleet_api_base_url"));
            account.setLinkedAt(instant(r, "linked_at"));
            return account;
        }
    }

    private static Double number(ResultSet r, String column) throws SQLException {
        return r.getObject(column, Double.class);
    }

    private static Instant instant(ResultSet r, String column) throws SQLException {
        OffsetDateTime t = r.getObject(column, OffsetDateTime.class);
        return t == null ? null : t.toInstant();
    }
}
