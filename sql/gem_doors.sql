-- =============================================================================
-- gem_accesscontrol :: SQL Schema for Universal Door Locks & Access Control
-- Compatible with oxmysql (MariaDB / MySQL 8+) — auto-created on server start
-- =============================================================================

CREATE TABLE IF NOT EXISTS `gem_doors` (
    `id` VARCHAR(64) NOT NULL PRIMARY KEY,
    `label` VARCHAR(80) NOT NULL,
    `category` VARCHAR(32) NOT NULL DEFAULT 'business',
    `door_type` VARCHAR(24) NOT NULL DEFAULT 'swing',
    `model_hash` BIGINT NOT NULL,
    `x` DOUBLE NOT NULL,
    `y` DOUBLE NOT NULL,
    `z` DOUBLE NOT NULL,
    `heading` DOUBLE NOT NULL DEFAULT 0,
    `pair_model_hash` BIGINT NULL,
    `pair_x` DOUBLE NULL,
    `pair_y` DOUBLE NULL,
    `pair_z` DOUBLE NULL,
    `handle_x` DOUBLE NULL,
    `handle_y` DOUBLE NULL,
    `handle_z` DOUBLE NULL,
    `locked` TINYINT(1) NOT NULL DEFAULT 1,
    `default_locked` TINYINT(1) NOT NULL DEFAULT 1,
    `mode` VARCHAR(16) NOT NULL DEFAULT 'manual',
    `allow_break_in` TINYINT(1) NOT NULL DEFAULT 0,
    `allowed_jobs` LONGTEXT NOT NULL,
    `allowed_chars` LONGTEXT NOT NULL,
    `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
