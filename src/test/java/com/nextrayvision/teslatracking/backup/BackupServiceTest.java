package com.nextrayvision.teslatracking.backup;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.nextrayvision.teslatracking.MongoTestSupport;
import com.nextrayvision.teslatracking.backup.BackupService.Backup;
import com.nextrayvision.teslatracking.model.OdometerReading;
import com.nextrayvision.teslatracking.model.OdometerReadingRepository;
import com.nextrayvision.teslatracking.model.Vehicle;
import com.nextrayvision.teslatracking.model.VehicleRepository;
import com.nextrayvision.teslatracking.places.GeocodedPlace;
import com.nextrayvision.teslatracking.places.GeocodedPlaceRepository;
import com.nextrayvision.teslatracking.places.SavedPlace;
import com.nextrayvision.teslatracking.places.SavedPlaceRepository;
import com.nextrayvision.teslatracking.tracking.PollingService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIf;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.json.AutoConfigureJson;
import org.springframework.boot.test.autoconfigure.data.mongo.DataMongoTest;
import org.springframework.data.mongodb.core.MongoTemplate;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

import java.time.Instant;
import java.util.List;
import java.util.function.Supplier;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

@DataMongoTest
@AutoConfigureJson
@EnabledIf("com.nextrayvision.teslatracking.MongoTestSupport#available")
class BackupServiceTest {

    @Autowired VehicleRepository vehicles;
    @Autowired OdometerReadingRepository readings;
    @Autowired SavedPlaceRepository savedPlaces;
    @Autowired GeocodedPlaceRepository geocoded;
    @Autowired MongoTemplate mongo;
    @Autowired ObjectMapper json;

    BackupService backups;

    @DynamicPropertySource
    static void mongo(DynamicPropertyRegistry registry) {
        MongoTestSupport.register(registry);
    }

    @BeforeEach
    void setUp() {
        mongo.getDb().drop();
        PollingService polling = mock(PollingService.class);
        when(polling.whilePaused(any())).thenAnswer(call -> call.<Supplier<?>>getArgument(0).get());
        backups = new BackupService(vehicles, readings, savedPlaces, geocoded, polling);

        Vehicle car = new Vehicle("5YJ3E1EA0KF000001");
        car.setDisplayName("Blue");
        car.setOdometerMiles(1012.5);
        vehicles.save(car);
        readings.save(new OdometerReading(car.getVin(), Instant.parse("2026-12-01T14:00:00Z"), 1000, null, 39.33, -76.63, null));
        readings.save(new OdometerReading(car.getVin(), Instant.parse("2026-12-01T14:20:00Z"), 1012.5, "D", 39.28, -76.58, 31.0)
                .withDestination("Giant", 39.338, -76.635));
        savedPlaces.save(new SavedPlace("Home", "1 Main St", 39.33, -76.63, 150));
        geocoded.save(new GeocodedPlace("39.2800,-76.5800", "Marina", "2401 Boston St", Instant.parse("2026-12-01T15:00:00Z"), 3));
    }

    @Test
    void aBackupRestoresEverythingItSaved() throws Exception {
        String file = json.writeValueAsString(backups.create());

        // Changes made after the backup are replaced by the restore.
        readings.save(new OdometerReading("5YJ3E1EA0KF000001", Instant.parse("2026-12-02T10:00:00Z"), 1050, null, null, null, null));
        savedPlaces.save(new SavedPlace("Work", 39.29, -76.61, 150));

        var counts = backups.restore(json.readValue(file, Backup.class));

        assertThat(counts).isEqualTo(new BackupService.Counts(1, 2, 1, 1));
        List<OdometerReading> history = readings.findByVinOrderByRecordedAtAsc("5YJ3E1EA0KF000001");
        assertThat(history).extracting(OdometerReading::getOdometerMiles).containsExactly(1000.0, 1012.5);
        assertThat(history.get(1).getShiftState()).isEqualTo("D");
        assertThat(history.get(1).getDestinationName()).isEqualTo("Giant");
        assertThat(history.get(1).getSpeedMph()).isEqualTo(31.0);
        assertThat(vehicles.findById("5YJ3E1EA0KF000001").orElseThrow().getDisplayName()).isEqualTo("Blue");
        assertThat(savedPlaces.findAll()).extracting(SavedPlace::getName).containsExactly("Home");
        assertThat(geocoded.findById("39.2800,-76.5800").orElseThrow().getVersion()).isEqualTo(3);
    }

    @Test
    void aFileThatIsNotABackupChangesNothing() {
        Backup other = new Backup("something-else", 1, Instant.now(), List.of(), List.of(), List.of(), List.of());
        Backup damaged = new Backup(BackupService.FORMAT, 1, Instant.now(), List.of(),
                List.of(new BackupService.ReadingData(null, null, 0, null, null, null, null, null, null, null)), List.of(), List.of());
        Backup newer = new Backup(BackupService.FORMAT, BackupService.VERSION + 1, Instant.now(), List.of(), List.of(), List.of(), List.of());

        assertThatThrownBy(() -> backups.restore(other)).isInstanceOf(IllegalArgumentException.class);
        assertThatThrownBy(() -> backups.restore(damaged)).hasMessageContaining("damaged");
        assertThatThrownBy(() -> backups.restore(newer)).hasMessageContaining("newer version");
        assertThat(readings.count()).isEqualTo(2);
        assertThat(savedPlaces.count()).isEqualTo(1);
    }
}
