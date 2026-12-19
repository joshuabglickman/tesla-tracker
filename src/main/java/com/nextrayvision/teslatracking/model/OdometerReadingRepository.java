package com.nextrayvision.teslatracking.model;

import org.springframework.data.mongodb.repository.MongoRepository;

import java.util.List;
import java.util.Optional;

public interface OdometerReadingRepository extends MongoRepository<OdometerReading, String> {

    List<OdometerReading> findByVinOrderByRecordedAtAsc(String vin);

    Optional<OdometerReading> findTopByVinOrderByRecordedAtDesc(String vin);
}
