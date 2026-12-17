# Databricks notebook source
# MAGIC %md
# MAGIC # Pipeline médaillon NYC Taxi (bronze → silver → gold)
# MAGIC
# MAGIC Notebook déployé par Terraform et exécuté par le job `job-<catalog>-pipeline-nyctaxi`.
# MAGIC
# MAGIC | Couche | Table | Rôle |
# MAGIC |---|---|---|
# MAGIC | bronze | `trips_raw` | Copie brute de la source + métadonnées d'ingestion |
# MAGIC | silver | `trips_clean` | Données nettoyées, typées, enrichies |
# MAGIC | gold | `daily_kpis` | Indicateurs prêts pour la BI (lecture seule pour tous) |
# MAGIC
# MAGIC Source : le jeu d'exemple `samples.nyctaxi.trips` fourni par Databricks.

# COMMAND ----------

dbutils.widgets.text("catalog", "lab_dataops", "Catalogue Unity Catalog")
catalog = dbutils.widgets.get("catalog")

spark.sql(f"USE CATALOG {catalog}")
print(f"Catalogue utilisé : {catalog}")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Bronze : ingestion brute

# COMMAND ----------

from pyspark.sql import functions as F

source_df = spark.table("samples.nyctaxi.trips")

bronze_df = (
    source_df
    .withColumn("_ingestion_ts", F.current_timestamp())
    .withColumn("_source", F.lit("samples.nyctaxi.trips"))
)

(
    bronze_df.write
    .mode("overwrite")
    .option("overwriteSchema", "true")
    .saveAsTable(f"{catalog}.bronze.trips_raw")
)

print(f"bronze.trips_raw : {spark.table(f'{catalog}.bronze.trips_raw').count()} lignes")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Silver : nettoyage et enrichissement

# COMMAND ----------

silver_df = (
    spark.table(f"{catalog}.bronze.trips_raw")
    # Règles de qualité : on écarte les trajets incohérents
    .filter(F.col("trip_distance") > 0)
    .filter(F.col("fare_amount") > 0)
    .filter(F.col("tpep_dropoff_datetime") > F.col("tpep_pickup_datetime"))
    # Enrichissement
    .withColumn("pickup_date", F.to_date("tpep_pickup_datetime"))
    .withColumn(
        "trip_duration_min",
        F.round(
            (F.unix_timestamp("tpep_dropoff_datetime") - F.unix_timestamp("tpep_pickup_datetime")) / 60,
            2,
        ),
    )
    .withColumn("price_per_mile", F.round(F.col("fare_amount") / F.col("trip_distance"), 2))
    .drop("_source")
)

(
    silver_df.write
    .mode("overwrite")
    .option("overwriteSchema", "true")
    .saveAsTable(f"{catalog}.silver.trips_clean")
)

bronze_count = spark.table(f"{catalog}.bronze.trips_raw").count()
silver_count = spark.table(f"{catalog}.silver.trips_clean").count()
print(f"silver.trips_clean : {silver_count} lignes ({bronze_count - silver_count} rejetées)")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Gold : indicateurs quotidiens

# COMMAND ----------

gold_df = (
    spark.table(f"{catalog}.silver.trips_clean")
    .groupBy("pickup_date")
    .agg(
        F.count("*").alias("nb_trips"),
        F.round(F.sum("fare_amount"), 2).alias("total_revenue"),
        F.round(F.avg("trip_distance"), 2).alias("avg_distance_miles"),
        F.round(F.avg("trip_duration_min"), 2).alias("avg_duration_min"),
    )
    .orderBy("pickup_date")
)

(
    gold_df.write
    .mode("overwrite")
    .option("overwriteSchema", "true")
    .saveAsTable(f"{catalog}.gold.daily_kpis")
)

spark.sql(f"COMMENT ON TABLE {catalog}.gold.daily_kpis IS 'KPI quotidiens NYC Taxi - couche gold'")

# COMMAND ----------

# MAGIC %md
# MAGIC ## Contrôles de qualité (le job échoue si un contrôle échoue)

# COMMAND ----------

gold_count = spark.table(f"{catalog}.gold.daily_kpis").count()

checks = {
    "bronze non vide": bronze_count > 0,
    "silver non vide": silver_count > 0,
    "taux de rejet < 20 %": (bronze_count - silver_count) / bronze_count < 0.20,
    "gold non vide": gold_count > 0,
}

for name, ok in checks.items():
    print(f"{'OK ' if ok else 'KO '} {name}")

failed = [name for name, ok in checks.items() if not ok]
if failed:
    raise AssertionError(f"Contrôles de qualité en échec : {failed}")

display(spark.table(f"{catalog}.gold.daily_kpis").limit(20))
