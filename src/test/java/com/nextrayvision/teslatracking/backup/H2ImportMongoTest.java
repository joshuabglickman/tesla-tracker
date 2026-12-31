package com.nextrayvision.teslatracking.backup;

import com.nextrayvision.teslatracking.MongoTestSupport;
import com.nextrayvision.teslatracking.model.OdometerReadingRepository;
import com.nextrayvision.teslatracking.model.TeslaAccountRepository;
import com.nextrayvision.teslatracking.model.VehicleRepository;
import com.nextrayvision.teslatracking.places.GeocodedPlaceRepository;
import com.nextrayvision.teslatracking.places.SavedPlaceRepository;
import com.nextrayvision.teslatracking.tesla.TeslaProperties;
import com.nextrayvision.teslatracking.tracking.PollingService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIf;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.data.mongodb.test.autoconfigure.DataMongoTest;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.util.function.Supplier;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

@DataMongoTest
@EnabledIf("com.nextrayvision.teslatracking.MongoTestSupport#available")
class H2ImportMongoTest {

    @Autowired VehicleRepository vehicles;
    @Autowired OdometerReadingRepository readings;
    @Autowired SavedPlaceRepository savedPlaces;
    @Autowired GeocodedPlaceRepository geocoded;
    @Autowired TeslaAccountRepository accounts;
    @Autowired MongoTemplate mongo;

    @TempDir Path dataDir;

    @DynamicPropertySource
    static void mongo(DynamicPropertyRegistry registry) {
        MongoTestSupport.register(registry);
    }

    private H2Import importer() {
        PollingService polling = mock(PollingService.class);
        when(polling.whilePaused(any())).thenAnswer(call -> call.<Supplier<?>>getArgument(0).get());
        TeslaProperties props = new TeslaProperties(null, null, null, null, null, null, null,
                dataDir.toString(), null, null, null);
        return new H2Import(props, new BackupService(vehicles, readings, savedPlaces, geocoded, polling), accounts, mongo);
    }

    @Test
    void importsTheOldDatabaseOnceAndKeepsItAsAFallback() throws Exception {
        mongo.getDb().drop();
        try (Connection db = DriverManager.getConnection("jdbc:h2:file:" + dataDir.resolve("tesla-tracking"), "sa", "")) {
            H2ImportTest.createOldDatabase(db);
        }

        importer().importIfNeeded();

        assertThat(readings.findByVinOrderByRecordedAtAsc("VIN1")).hasSize(2);
        assertThat(vehicles.count()).isEqualTo(1);
        assertThat(savedPlaces.findAll()).extracting(p -> p.getName()).containsExactly("Home");
        assertThat(geocoded.count()).isEqualTo(1);
        assertThat(accounts.findById(1L).orElseThrow().getRefreshToken()).isEqualTo("refresh");
        assertThat(dataDir.resolve("tesla-tracking.mv.db")).doesNotExist();
        assertThat(dataDir.resolve("tesla-tracking.mv.db.migrated")).exists();

        // Even if the old file comes back, newer data in MongoDB is never overwritten by it.
        Files.copy(dataDir.resolve("tesla-tracking.mv.db.migrated"), dataDir.resolve("tesla-tracking.mv.db"));
        savedPlaces.deleteAll();
        importer().importIfNeeded();
        assertThat(savedPlaces.count()).isZero();
    }
}
