package com.nextrayvision.teslatracking;

import com.mongodb.client.MongoClient;
import com.mongodb.client.MongoClients;
import org.bson.Document;
import org.springframework.test.context.DynamicPropertyRegistry;

/**
 * Tests that need MongoDB use the one in -Dmongo.test.uri, or localhost:27017, with their own database.
 * Annotate them with {@code @EnabledIf("com.nextrayvision.teslatracking.MongoTestSupport#available")} so they
 * are skipped when no MongoDB is running.
 */
public final class MongoTestSupport {

    public static final String SERVER = System.getProperty("mongo.test.uri", "mongodb://localhost:27017");
    public static final String DATABASE = "tesla-miles-test";

    private MongoTestSupport() {
    }

    public static boolean available() {
        try (MongoClient client = MongoClients.create(SERVER + "/?serverSelectionTimeoutMS=1500")) {
            client.getDatabase("admin").runCommand(new Document("ping", 1));
            return true;
        } catch (RuntimeException e) {
            return false;
        }
    }

    public static void register(DynamicPropertyRegistry registry) {
        registry.add("spring.data.mongodb.uri", () -> SERVER + "/" + DATABASE);
    }
}
