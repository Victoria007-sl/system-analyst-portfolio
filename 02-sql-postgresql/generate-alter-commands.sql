-- Выполняется в first_db. Запрос формирует команды для second_db, но не запускает их.
-- Подключение к second_db через dblink должно быть настроено заранее.
-- Перед выполнением полученных команд нужно проверить данные в таблицах.

WITH
-- Если технические названия полей различаются, их соответствие указывается здесь.
-- Пример: ('hr', 'archive', 'reports', 'period', 'old_period')
rename_map AS (
    SELECT NULL::text AS schema_first, NULL::text AS schema_second,
           NULL::text AS table_name, NULL::text AS column_first,
           NULL::text AS column_second
    WHERE false
),
first_tables AS (
    SELECT n.nspname::text AS schema_name, c.relname::text AS table_name
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE c.relkind = 'r' AND NOT c.relispartition
      AND n.nspname NOT IN ('pg_catalog', 'information_schema')
      AND n.nspname NOT LIKE 'pg_toast%'
      AND n.nspname NOT LIKE 'pg_temp%'
),
second_tables AS (
    SELECT * FROM dblink(
        'host=localhost port=5432 dbname=second_db user=postgres',
        $sql$
            SELECT n.nspname::text, c.relname::text
            FROM pg_catalog.pg_class c
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE c.relkind = 'r' AND NOT c.relispartition
              AND n.nspname NOT IN ('pg_catalog', 'information_schema')
              AND n.nspname NOT LIKE 'pg_toast%'
              AND n.nspname NOT LIKE 'pg_temp%'
        $sql$
    ) AS t(schema_name text, table_name text)
),
-- Таблицу справа сравниваем, только когда слева найден один вариант.
table_pairs AS (
    SELECT f.schema_name AS schema_first, s.schema_name AS schema_second,
           f.table_name
    FROM first_tables f
    JOIN second_tables s ON f.table_name = s.table_name
    WHERE (SELECT count(*) FROM first_tables x
           WHERE x.table_name = f.table_name) = 1
),
first_columns AS (
    SELECT n.nspname::text AS schema_name, c.relname::text AS table_name,
           a.attname::text AS column_name,
           replace(format_type(a.atttypid, a.atttypmod),
                   'character varying', 'varchar') AS field_type,
           a.attnotnull AS required,
           col_description(a.attrelid, a.attnum) AS field_comment
    FROM pg_catalog.pg_attribute a
    JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE a.attnum > 0 AND NOT a.attisdropped
      AND c.relkind = 'r' AND NOT c.relispartition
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
                   a.attnotnull,
                   col_description(a.attrelid, a.attnum)
            FROM pg_catalog.pg_attribute a
            JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE a.attnum > 0 AND NOT a.attisdropped
              AND c.relkind = 'r' AND NOT c.relispartition
              AND n.nspname NOT IN ('pg_catalog', 'information_schema')
              AND n.nspname NOT LIKE 'pg_toast%'
              AND n.nspname NOT LIKE 'pg_temp%'
        $sql$
    ) AS t(schema_name text, table_name text, column_name text,
           field_type text, required boolean, field_comment text)
),
first_fields AS (
    SELECT p.schema_first, p.schema_second, p.table_name,
           f.column_name, f.field_type, f.required, f.field_comment
    FROM table_pairs p
    JOIN first_columns f ON f.schema_name = p.schema_first
                        AND f.table_name = p.table_name
),
second_fields AS (
    SELECT p.schema_first, p.schema_second, p.table_name,
           s.column_name, s.field_type, s.required, s.field_comment,
           coalesce(m.column_first, s.column_name) AS match_name
    FROM table_pairs p
    JOIN second_columns s ON s.schema_name = p.schema_second
                         AND s.table_name = p.table_name
    LEFT JOIN rename_map m ON m.schema_first = p.schema_first
                          AND m.schema_second = p.schema_second
                          AND m.table_name = p.table_name
                          AND m.column_second = s.column_name
),
field_pairs AS (
    SELECT coalesce(f.schema_second, s.schema_second) AS schema_second,
           coalesce(f.table_name, s.table_name) AS table_name,
           f.column_name AS column_first, s.column_name AS column_second,
           f.field_type AS type_first, s.field_type AS type_second,
           f.required AS required_first, s.required AS required_second,
           f.field_comment AS comment_first, s.field_comment AS comment_second
    FROM first_fields f
    FULL JOIN second_fields s
      ON f.schema_first = s.schema_first
     AND f.schema_second = s.schema_second
     AND f.table_name = s.table_name
     AND f.column_name = s.match_name
),
commands AS (
    -- Добавляем столбцы, которых нет во второй базе.
    SELECT 1 AS step, p.schema_second, p.table_name,
           p.column_first AS column_name,
           format('ALTER TABLE %I.%I ADD COLUMN %I %s;',
                  p.schema_second, p.table_name, p.column_first, p.type_first) AS sql_command
    FROM field_pairs p WHERE p.column_second IS NULL

    UNION ALL

    -- Переименовываем только столбцы из rename_map.
    SELECT 2, p.schema_second, p.table_name, p.column_first,
           format('ALTER TABLE %I.%I RENAME COLUMN %I TO %I;',
                  p.schema_second, p.table_name, p.column_second, p.column_first)
    FROM field_pairs p
    WHERE p.column_first IS NOT NULL AND p.column_second IS NOT NULL
      AND p.column_first <> p.column_second

    UNION ALL

    -- Приводим типы и размерности к первой базе.
    SELECT 3, p.schema_second, p.table_name, p.column_first,
           format('ALTER TABLE %I.%I ALTER COLUMN %I TYPE %s;',
                  p.schema_second, p.table_name, p.column_first, p.type_first)
    FROM field_pairs p
    WHERE p.column_first IS NOT NULL AND p.column_second IS NOT NULL
      AND p.type_first IS DISTINCT FROM p.type_second

    UNION ALL

    -- Проверяем обязательность, в том числе у добавленных столбцов.
    SELECT 4, p.schema_second, p.table_name, p.column_first,
           CASE WHEN p.required_first
                THEN format('ALTER TABLE %I.%I ALTER COLUMN %I SET NOT NULL;',
                            p.schema_second, p.table_name, p.column_first)
                ELSE format('ALTER TABLE %I.%I ALTER COLUMN %I DROP NOT NULL;',
                            p.schema_second, p.table_name, p.column_first)
           END
    FROM field_pairs p
    WHERE p.column_first IS NOT NULL
      AND (p.column_second IS NULL AND p.required_first
        OR p.column_second IS NOT NULL
           AND p.required_first IS DISTINCT FROM p.required_second)

    UNION ALL

    -- Если комментарии различаются, берём описание из первой базы.
    SELECT 5, p.schema_second, p.table_name, p.column_first,
           format('COMMENT ON COLUMN %I.%I.%I IS %L;',
                  p.schema_second, p.table_name, p.column_first, p.comment_first)
    FROM field_pairs p
    WHERE p.column_first IS NOT NULL
      AND (p.column_second IS NULL AND p.comment_first IS NOT NULL
        OR p.column_second IS NOT NULL
           AND p.comment_first IS DISTINCT FROM p.comment_second)

    UNION ALL

    -- Дополнительные столбцы справа не удаляем автоматически.
    SELECT 6, p.schema_second, p.table_name, p.column_second,
           format('-- Дополнительное поле справа: %I.%I.%I. Удаление не выполняется.',
                  p.schema_second, p.table_name, p.column_second)
    FROM field_pairs p
    WHERE p.column_first IS NULL

    UNION ALL

    SELECT 0, s.schema_name, s.table_name, NULL::text,
           format('-- Для %I.%I есть несколько таблиц-образцов. Нужен выбор схемы.',
                  s.schema_name, s.table_name)
    FROM second_tables s
    JOIN first_tables f ON f.table_name = s.table_name
    GROUP BY s.schema_name, s.table_name
    HAVING count(*) > 1
)
SELECT coalesce(
    string_agg(sql_command, E'\n' ORDER BY step, schema_second, table_name, column_name),
    '-- Различий нет.'
) AS sql_script
FROM commands;
