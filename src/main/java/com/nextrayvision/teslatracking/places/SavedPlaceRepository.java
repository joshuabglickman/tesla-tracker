package com.nextrayvision.teslatracking.places;

import org.springframework.data.mongodb.repository.MongoRepository;

public interface SavedPlaceRepository extends MongoRepository<SavedPlace, String> {
}
