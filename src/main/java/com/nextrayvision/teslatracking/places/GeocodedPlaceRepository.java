package com.nextrayvision.teslatracking.places;

import org.springframework.data.mongodb.repository.MongoRepository;

public interface GeocodedPlaceRepository extends MongoRepository<GeocodedPlace, String> {
}
