package com.nextrayvision.teslatracking.web;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.nextrayvision.teslatracking.backup.BackupService;
import com.nextrayvision.teslatracking.backup.BackupService.Backup;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.time.LocalDate;
import java.util.Map;

/** Download everything as a JSON backup file, and restore from one. */
@RestController
@RequestMapping("/api/backup")
public class BackupController {

    private final BackupService backups;
    private final ObjectMapper json;

    public BackupController(BackupService backups, ObjectMapper json) {
        this.backups = backups;
        this.json = json;
    }

    @GetMapping(produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Backup> download() {
        return ResponseEntity.ok()
                .header(HttpHeaders.CONTENT_DISPOSITION,
                        "attachment; filename=\"tesla-miles-backup-" + LocalDate.now() + ".json\"")
                .body(backups.create());
    }

    /** Replaces all recorded data with the backup's. The body is the backup file as downloaded. */
    @PostMapping(path = "/restore", consumes = MediaType.ALL_VALUE)
    public ResponseEntity<?> restore(@RequestBody String body) {
        Backup backup;
        try {
            backup = json.readValue(body, Backup.class);
        } catch (JsonProcessingException e) {
            return ResponseEntity.badRequest().body(Map.of("error", "That file isn't a Tesla Miles backup (it isn't valid JSON)."));
        }
        try {
            return ResponseEntity.ok(backups.restore(backup));
        } catch (IllegalArgumentException e) {
            return ResponseEntity.badRequest().body(Map.of("error", e.getMessage()));
        }
    }
}
