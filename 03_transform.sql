\set ON_ERROR_STOP ON
\encoding UTF8

CREATE SCHEMA IF NOT EXISTS gold;

-- DIM_USER

CREATE TABLE gold.dim_user(
    user_id INT NOT NULL UNIQUE,
    gender CHAR(1) NOT NULL CHECK(gender in ('M', 'F')),
    zip_code VARCHAR(10),
    age_group VARCHAR(20) NOT NULL,
    occupation VARCHAR(50) NOT NULL
);

-- DIM_MOVIE

CREATE TABLE gold.dim_movie(
    movie_id INT NOT NULL UNIQUE,
    title VARCHAR(200) NOT NULL,
    release_year INT,
    genre_name VARCHAR(200) NOT NULL -- VŠETKY ŽÁNRE BUDÚ V JEDNOM RIADKU
);

-- DIM_DATE

CREATE TABLE gold.dim_date(
    date_id INT PRIMARY KEY,
    rated_at DATE NOT NULL UNIQUE,
    day INT NOT NULL,
    month INT NOT NULL,
    year INT NOT NULL,
    date_of_week INT NOT NULL,
    day_name VARCHAR(10) NOT NULL,
    week INT NOT NULL,
    month_name VARCHAR(10) NOT NULL,
    quartar INT NOT NULL
);

-- DIM_TIME

CREATE TABLE gold.dim_time(
    time_id INT PRIMARY KEY,
    rated_time TIME NOT NULL UNIQUE,
    hour INT NOT NULL,
    minute INT NOT NULL,
    second INT NOT NULL,
    time_of_day VARCHAR(10) NOT NULL
);

-- FACT_RATING

CREATE TABLE gold.fact_rating(
    rating_id INT PRIMARY KEY,
    user_id INT NOT NULL REFERENCES gold.dim_user(user_id),
    movie_id INT NOT NULL REFERENCES gold.dim_movie(movie_id),
    date_id INT NOT NULL REFERENCES gold.dim_date(date_id),
    time_id INT NOT NULL REFERENCES gold.dim_time(time_id),
    rating NUMERIC(2,1) NOT NULL CHECK(rating BETWEEN 1 AND 5),
    rating_count INT NOT NULL, -- POČET VŠETKÝCH HODNOTENÍ FILMU
    rating_percentage INT NOT NULL -- HODNOTENIE V PERCENTÁCH
);

-- INDEXY NA CUDZIE KĽÚČE PRETOŽE POSTGRE NEVYTVÁRA AUTOMATICKY

CREATE INDEX ON gold.fact_rating(user_id);
CREATE INDEX ON gold.fact_rating(movie_id);
CREATE INDEX ON gold.fact_rating(date_id);
CREATE INDEX ON gold.fact_rating(time_id);

BEGIN;

TRUNCATE gold.fact_rating,
gold.dim_user,
gold.dim_movie,
gold.dim_date,
gold.dim_time; -- gold.dim_time RESTART IDENTITY; V PRÍPADE AUTOINCREMENTU

-- DIM_USER
INSERT INTO
    gold.dim_user(
        user_id,
        gender,
        zip_code,
        age_group,
        occupation,
    )
SELECT u.user_id, u.gender, u.zip_code, COALESCE(a.age_group_name, 'unknown'), COALESCE(o.occupation_name, 'unknown')
FROM silver.stg_users u
    LEFT JOIN silver.stg_age_groups a ON a.age_group_id = u.age
    LEFT JOIN silver.stg_occupations o ON o.occupation_id = u.occupation_id
ORDER BY u.user_id;

-- DIM_MOVIE

INSERT INTO
    gold.dim_movie(
        movie_id,
        title,
        release_year,
        genre_name
    )
SELECT m.movie_id, m.title, m.release_year, COALESCE(g.genre_name, 'unknown')
FROM silver.stg_movies m
    LEFT JOIN (
        SELECT gm.movie_id, STRING_AGG(
            g.genre_name, ' ,'
            ORDER BY g.genre_name
        ) AS genre_name
        FROM sivler.stg.genre_movies gm
            JOIN silver.stg_genres g ON g.genre_id = gm.genre_id
        GROUP BY
            gm.movie_id
    ) g ON g.movie_id = m.movie_id
ORDER BY m.movie_id;

-- DIM_DATE
INSERT INTO gold.dim_date(
    date_id,
    rated_at,
    day,
    month,
    year,
    day_of_week,
    day_name,
    week,
    month_name,
    quarter
)
SELECT DISTINCT
    TO_CHAR(r.rated_at, 'YYYYMMDD')::INT AS date_id,
    r.rated_at::DATE AS rated_at,
    EXTRACT(DAY FROM r.rated_at)::INT AS day,
    EXTRACT(MONTH FROM r.rated_at)::INT AS month,
    EXTRACT(YEAR FROM r.rated_at)::INT AS year,
    EXTRACT(ISODOW FROM r.rated_at)::INT AS day_of_week,
    TRIM(TO_CHAR(r.rated_at, 'Day')) AS day_name,
    EXTRACT(WEEK FROM r.rated_at)::INT AS week,
    TRIM(TO_CHAR(r.rated_at, 'Month')) AS month_name,
    EXTRACT(QUARTER FROM r.rated_at)::INT AS quarter
FROM silver.stg_ratings r
WHERE r.rated_at IS NOT NULL
ORDER BY date_id;

-- DIM_TIME
INSERT INTO gold.dim_time(
    time_id,
    rated_time,
    hour,
    minute,
    second,
    time_of_day
)
SELECT DISTINCT
    TO_CHAR(r.rated_at, 'HH24MISS')::INT AS time_id,
    r.rated_at::TIME(0) AS rated_time,
    EXTRACT(HOUR FROM r.rated_at)::INT AS hour,
    EXTRACT(MINUTE FROM r.rated_at)::INT AS minute,
    EXTRACT(SECOND FROM r.rated_at)::INT AS second,
    CASE 
        WHEN EXTRACT(HOUR FROM r.rated_at) BETWEEN 6 AND 11 THEN 'Morning'
        WHEN EXTRACT(HOUR FROM r.rated_at) BETWEEN 12 AND 17 THEN 'Afternoon'
        WHEN EXTRACT(HOUR FROM r.rated_at) BETWEEN 18 AND 21 THEN 'Evening'
        ELSE 'Night'
    END AS time_of_day
FROM silver.stg_ratings r
WHERE r.rated_at IS NOT NULL
ORDER BY time_id;

-- FACT_RATING
INSERT INTO gold.fact_rating(
    rating_id,
    user_id,
    movie_id,
    date_id,
    time_id,
    rating,
    rating_count,
    rating_percentage
)
SELECT 
    r.rating_id,
    r.user_id,
    r.movie_id,
    TO_CHAR(r.rated_at, 'YYYYMMDD')::INT AS date_id,
    TO_CHAR(r.rated_at, 'HH24MISS')::INT AS time_id,
    r.rating,
    COUNT(*) OVER(PARTITION BY r.movie_id) AS rating_count,
    ROUND((r.rating / 5.0) * 100)::INT AS rating_percentage
FROM silver.stg_ratings r
ORDER BY r.rating_id;

COMMIT;