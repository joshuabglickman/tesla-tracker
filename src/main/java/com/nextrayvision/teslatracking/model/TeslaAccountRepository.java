package com.nextrayvision.teslatracking.model;

import org.springframework.data.mongodb.repository.MongoRepository;

public interface TeslaAccountRepository extends MongoRepository<TeslaAccount, Long> {
}
