package com.nextrayvision.teslatracking.backup;

import com.nextrayvision.teslatracking.model.OdometerReading;
import com.nextrayvision.teslatracking.model.OdometerReadingRepository;
import com.nextrayvision.teslatracking.model.Vehicle;
import com.nextrayvision.teslatracking.model.VehicleRepository;
import com.nextrayvision.teslatracking.places.GeocodedPlace;
import com.nextrayvision.teslatracking.places.GeocodedPlaceRepository;
import com.nextrayvision.teslatracking.places.SavedPlace;
import com.nextrayvision.teslatracking.places.SavedPlaceRepository;
import com.nextrayvision.teslatracking.tracking.PollingService;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.Comparator;
import java.util.List;

/**
 * Saves all recorded data to one JSON document and puts it back. The Tesla sign-in is left out: it is a
 * secret, and its refresh token is single use, so an old copy would no longer work anyway.
 */
@Service
public class BackupService {

    public static final String FORMAT = "tesla-miles-backup";
    public static final int VERSION = 1;

    private final VehicleRepository vehicles;
    private final OdometerReadingRepository readings;
    private final SavedPlaceRepository savedPlaces;
    private final GeocodedPlaceRepository geocoded;
    private final PollingService polling;

    public BackupService(VehicleRepository vehicles, OdometerReadingRepository readings, SavedPlaceRepository savedPlaces,
                         GeocodedPlaceRepository geocoded, PollingService polling) {
        this.vehicles = vehicles;
        this.readings = readings;
        this.savedPlaces = savedPlaces;
        this.geocoded = geocoded;
        this.polling = polling;
    }

    public record Backup(String format, Integer version, Instant createdAt, List<VehicleData> vehicles,
                         List<ReadingData> readings, List<PlaceData> places, List<AddressData> addresses) {
    }

    public record VehicleData(String vin, String displayName, String state, String shiftState, Double odometerMiles,
                              Double latitude, Double longitude, Instant lastSeenAt, Instant lastDataAt) {
    }

    public record ReadingData(String vin, Instant recordedAt, double odometerMiles, String shiftState,
                              Double latitude, Double longitude, Double speedMph,
                              String destinationName, Double destinationLatitude, Double destinationLongitude) {
    }

    public record PlaceData(String name, String address, double latitude, double longitude, double radiusMeters) {
    }

    /** Cached address lookups, so a restored copy doesn't have to look every spot up again. */
    public record AddressData(String coordKey, String name, String address, Instant resolvedAt, Integer version) {
    }

    public record Counts(int vehicles, int readings, int places, int addresses) {
    }

    public Backup create() {
        return new Backup(FORMAT, VERSION, Instant.now(),
                vehicles.findAll().stream().map(v -> new VehicleData(v.getVin(), v.getDisplayName(), v.getState(),
                        v.getShiftState(), v.getOdometerMiles(), v.getLatitude(), v.getLongitude(),
                        v.getLastSeenAt(), v.getLastDataAt())).toList(),
                readings.findAll().stream()
                        .sorted(Comparator.comparing(OdometerReading::getVin).thenComparing(OdometerReading::getRecordedAt))
                        .map(r -> new ReadingData(r.getVin(), r.getRecordedAt(), r.getOdometerMiles(), r.getShiftState(),
                                r.getLatitude(), r.getLongitude(), r.getSpeedMph(),
                                r.getDestinationName(), r.getDestinationLatitude(), r.getDestinationLongitude())).toList(),
                savedPlaces.findAll().stream().map(p -> new PlaceData(p.getName(), p.getAddress(),
                        p.getLatitude(), p.getLongitude(), p.getRadiusMeters())).toList(),
                geocoded.findAll().stream().map(g -> new AddressData(g.getCoordKey(), g.getName(), g.getAddress(),
                        g.getResolvedAt(), g.getVersion())).toList());
    }

    /**
     * Replaces all recorded data with the backup's. Everything is checked before anything is deleted, so a bad
     * file leaves the current data as it was. (A standalone MongoDB server can't replace several collections in
     * one transaction, so if MongoDB itself fails partway, restoring the same file again finishes the job.)
     *
     * @throws IllegalArgumentException if the document isn't a usable backup
     */
    public Counts restore(Backup backup) {
        validate(backup);
        return polling.whilePaused(() -> {
            readings.deleteAll();
            vehicles.deleteAll();
            savedPlaces.deleteAll();
            geocoded.deleteAll();

            vehicles.saveAll(list(backup.vehicles()).stream().map(BackupService::toVehicle).toList());
            readings.saveAll(list(backup.readings()).stream().map(r -> new OdometerReading(r.vin(), r.recordedAt(),
                    r.odometerMiles(), r.shiftState(), r.latitude(), r.longitude(), r.speedMph())
                    .withDestination(r.destinationName(), r.destinationLatitude(), r.destinationLongitude())).toList());
            savedPlaces.saveAll(list(backup.places()).stream().map(p -> new SavedPlace(p.name(), p.address(),
                    p.latitude(), p.longitude(), p.radiusMeters())).toList());
            geocoded.saveAll(list(backup.addresses()).stream().map(a -> new GeocodedPlace(a.coordKey(), a.name(),
                    a.address(), a.resolvedAt(), a.version() == null ? 0 : a.version())).toList());
            return new Counts(list(backup.vehicles()).size(), list(backup.readings()).size(),
                    list(backup.places()).size(), list(backup.addresses()).size());
        });
    }

    static void validate(Backup backup) {
        if (backup == null || !FORMAT.equals(backup.format())) {
            throw new IllegalArgumentException("That file isn't a Tesla Miles backup.");
        }
        if (backup.version() == null || backup.version() > VERSION) {
            throw new IllegalArgumentException("That backup was made by a newer version of this app. Update the app first.");
        }
        for (VehicleData v : list(backup.vehicles())) {
            require(v != null && notBlank(v.vin()), "a vehicle without a VIN");
        }
        for (ReadingData r : list(backup.readings())) {
            require(r != null && notBlank(r.vin()) && r.recordedAt() != null, "a reading without a VIN or time");
        }
        for (PlaceData p : list(backup.places())) {
            require(p != null && notBlank(p.name()), "a named place without a name");
        }
        for (AddressData a : list(backup.addresses())) {
            require(a != null && notBlank(a.coordKey()), "an address without a position");
        }
    }

    private static Vehicle toVehicle(VehicleData data) {
        Vehicle v = new Vehicle(data.vin());
        v.setDisplayName(data.displayName());
        v.setState(data.state());
        v.setShiftState(data.shiftState());
        v.setOdometerMiles(data.odometerMiles());
        v.setLatitude(data.latitude());
        v.setLongitude(data.longitude());
        v.setLastSeenAt(data.lastSeenAt());
        v.setLastDataAt(data.lastDataAt());
        return v;
    }

    private static void require(boolean ok, String what) {
        if (!ok) {
            throw new IllegalArgumentException("The backup is damaged: it has " + what + ".");
        }
    }

    private static boolean notBlank(String s) {
        return s != null && !s.isBlank();
    }

    private static <T> List<T> list(List<T> items) {
        return items == null ? List.of() : items;
    }
}
