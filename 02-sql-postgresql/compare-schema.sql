-- Сравнение таблиц из first_db и second_db.
-- Выполняется в first_db, для second_db используется dblink.
-- Здесь два запроса, их можно запускать по отдельности.

-- Таблицы с одинаковыми названиями

SELECT
    f.table_schema AS schema_first,
    s.table_schema AS schema_second,
    f.table_name
FROM information_schema.tables f
JOIN dblink(
    'host=localhost port=5432 dbname=second_db user=postgres',
    $sql$
        SELECT table_schema::text, table_name::text
        FROM information_schema.tables
        WHERE table_type = 'BASE TABLE'
          AND table_schema NOT IN ('pg_catalog', 'information_schema')
          AND table_schema NOT LIKE 'pg_toast%'
          AND table_schema NOT LIKE 'pg_temp%'
    $sql$
) AS s(table_schema text, table_name text)
    ON f.table_name = s.table_name
WHERE f.table_type = 'BASE TABLE'
  AND f.table_schema NOT IN ('pg_catalog', 'information_schema')
  AND f.table_schema NOT LIKE 'pg_toast%'
  AND f.table_schema NOT LIKE 'pg_temp%'
ORDER BY f.table_schema, s.table_schema, f.table_name;


-- Сравнение полей найденных таблиц

WITH
-- Если названия столбцов отличаются, соответствия можно указать здесь.
-- Например:
-- rename_map AS (
--     SELECT * FROM (VALUES
--         ('hr', 'archive', 'reports', 'period', 'report_period')
--     ) AS x(schema_first, schema_second, table_name, column_first, column_second)
-- ),
rename_map AS (
    SELECT NULL::text AS schema_first, NULL::text AS schema_second,
           NULL::text AS table_name, NULL::text AS column_first,
           NULL::text AS column_second
    WHERE false
),
first_tables AS (
    SELECT table_schema::text AS schema_name, table_name::text
    FROM information_schema.tables
    WHERE table_type = 'BASE TABLE'
      AND table_schema NOT IN ('pg_catalog', 'information_schema')
      AND table_schema NOT LIKE 'pg_toast%'
      AND table_schema NOT LIKE 'pg_temp%'
),
second_tables AS (
    SELECT * FROM dblink(
        'host=localhost port=5432 dbname=second_db user=postgres',
        $sql$
            SELECT table_schema::text, table_name::text
            FROM information_schema.tables
            WHERE table_type = 'BASE TABLE'
              AND table_schema NOT IN ('pg_catalog', 'information_schema')
              AND table_schema NOT LIKE 'pg_toast%'
              AND table_schema NOT LIKE 'pg_temp%'
        $sql$
    ) AS t(schema_name text, table_name text)
),
table_pairs AS (
    SELECT f.schema_name AS schema_first, s.schema_name AS schema_second,
           f.table_name
    FROM first_tables f
    JOIN second_tables s ON f.table_name = s.table_name
),
first_columns AS (
    SELECT n.nspname::text AS schema_name, c.relname::text AS table_name,
           a.attname::text AS column_name,
           replace(format_type(a.atttypid, a.atttypmod),
                   'character varying', 'varchar') AS field_type,
           CASE WHEN a.attnotnull THEN 'not null' ELSE 'null' END AS nullable,
           coalesce(col_description(a.attrelid, a.attnum), a.attname::text) AS field_name
    FROM pg_catalog.pg_attribute a
    JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE a.attnum > 0 AND NOT a.attisdropped
      AND c.relkind IN ('r', 'p')
      AND n.nspname NOT IN ('pg_catalog', 'information_schema')
      AND n.nspname NOT LIKE 'pg_toast%'
      AND n.nspname NOT LIKE 'pg_temp%'
),
second_columns AS (
    SELECT * FROM dblink(
        'host=localhost port=5432 dbname=second_db user=postgres',
        $sql$
            SELECT n.nspname::text, c.relname::text, a.attname::text,
                   replace(format_type(a.atttypid, a.atttypmod),
                           'character varying', 'varchar')::text,
                   CASE WHEN a.attnotnull THEN 'not null' ELSE 'null' END::text,
                   coalesce(col_description(a.attrelid, a.attnum), a.attname::text)
            FROM pg_catalog.pg_attribute a
            JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE a.attnum > 0 AND NOT a.attisdropped
              AND c.relkind IN ('r', 'p')
              AND n.nspname NOT IN ('pg_catalog', 'information_schema')
              AND n.nspname NOT LIKE 'pg_toast%'
              AND n.nspname NOT LIKE 'pg_temp%'
        $sql$
    ) AS t(schema_name text, table_name text, column_name text,
           field_type text, nullable text, field_name text)
),
first_fields AS (
    SELECT p.schema_first, p.schema_second, p.table_name,
           f.column_name, f.field_type, f.nullable, f.field_name
    FROM table_pairs p
    JOIN first_columns f
      ON f.schema_name = p.schema_first AND f.table_name = p.table_name
),
second_fields AS (
    SELECT p.schema_first, p.schema_second, p.table_name,
           s.column_name, s.field_type, s.nullable, s.field_name,
           coalesce(m.column_first, s.column_name) AS match_name
    FROM table_pairs p
    JOIN second_columns s
      ON s.schema_name = p.schema_second AND s.table_name = p.table_name
    LEFT JOIN rename_map m
      ON m.schema_first = p.schema_first
     AND m.schema_second = p.schema_second
     AND m.table_name = p.table_name
     AND m.column_second = s.column_name
)
SELECT coalesce(f.schema_first, s.schema_first) AS schema_first,
       coalesce(f.schema_second, s.schema_second) AS schema_second,
       coalesce(f.table_name, s.table_name) AS table_name,
       coalesce(f.column_name, s.column_name) AS column_name,
       concat(coalesce(f.field_type, 'отсутствует'), chr(92),
              coalesce(s.field_type, 'отсутствует')) AS types,
       concat(coalesce(f.nullable, 'отсутствует'), chr(92),
              coalesce(s.nullable, 'отсутствует')) AS nullable,
       concat(coalesce(f.field_name, 'отсутствует'), chr(92),
              coalesce(s.field_name, 'отсутствует')) AS column_names
FROM first_fields f
FULL JOIN second_fields s
  ON f.schema_first = s.schema_first
 AND f.schema_second = s.schema_second
 AND f.table_name = s.table_name
 AND f.column_name = s.match_name
WHERE f.column_name IS NULL OR s.column_name IS NULL
   OR f.field_type IS DISTINCT FROM s.field_type
   OR f.nullable IS DISTINCT FROM s.nullable
   OR f.column_name IS DISTINCT FROM s.column_name
ORDER BY schema_first, schema_second, table_name, column_name;
