-- ============================================================
-- Vérifications de gouvernance Unity Catalog
-- À exécuter dans un notebook SQL ou dans le SQL Editor Databricks.
-- ============================================================

-- 1. Objets créés par Terraform
SHOW CATALOGS LIKE 'lab_dataops';
SHOW SCHEMAS IN lab_dataops;
SHOW VOLUMES IN lab_dataops.bronze;
SHOW STORAGE CREDENTIALS;
SHOW EXTERNAL LOCATIONS;

-- 2. Droits accordés (doivent correspondre à grants.tf)
SHOW GRANTS ON CATALOG lab_dataops;
SHOW GRANTS ON SCHEMA lab_dataops.gold;
SHOW GRANTS `account users` ON SCHEMA lab_dataops.gold;

-- 3. Où sont réellement stockées les tables managées ?
--    La colonne "Location" doit pointer vers votre compte ADLS Gen2.
DESCRIBE DETAIL lab_dataops.gold.daily_kpis;

-- 4. Lignage et historique Delta
DESCRIBE HISTORY lab_dataops.silver.trips_clean;

-- 5. Journal d'audit Unity Catalog via les tables système
--    (nécessite l'activation du schéma system.access par un admin du compte)
SELECT event_time, user_identity.email, action_name, request_params
FROM system.access.audit
WHERE service_name = 'unityCatalog'
  AND event_date >= current_date() - INTERVAL 1 DAY
ORDER BY event_time DESC
LIMIT 50;
