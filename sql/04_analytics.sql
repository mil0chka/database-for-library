-- =====================================================================
-- 04_analytics.sql  Аналитические запросы и представления для дашборда
-- Период анализа хранится в служебной таблице report_period, поэтому
-- одни и те же запросы работают и в консоли, и в Yandex DataLens.
-- Все показатели считаются по тому, что было известно на конец периода:
-- возвраты, оценки, анкеты и выдачи позже end_date в расчёт не попадают,
-- поэтому отчёт можно получить и на прошлую дату, изменив одну строку report_period.
-- =====================================================================
USE library;

DROP TABLE IF EXISTS report_period;
CREATE TABLE report_period (
  id            TINYINT  NOT NULL DEFAULT 1 PRIMARY KEY,
  start_date    DATE     NOT NULL,
  end_date      DATE     NOT NULL,
  max_wait_days SMALLINT NOT NULL DEFAULT 30,   -- допустимое ожидание книги в очереди, дней
  CONSTRAINT chk_period_single CHECK (id = 1),
  CONSTRAINT chk_period_dates  CHECK (end_date >= start_date)
);
INSERT INTO report_period (id, start_date, end_date) VALUES (1, '2025-11-01', '2026-10-31');

-- ---------------------------------------------------------------------
-- Q1. Популярность книг: выдачи, читатели, средний фонд, обращаемость (формула 1),
--     очередь, оценка и рекомендуемая докупка (формула 2).
--     В представлении все книги, бывшие в фонде в периоде; обращаемость и места
--     считаются только для книг со средним фондом не меньше 0,25 (in_rating = 1),
--     а докупка по очереди – для всех, в том числе для только что поступивших.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_book_stats AS
WITH per AS (
  SELECT start_date AS d1, end_date AS d2, DATEDIFF(end_date, start_date) + 1 AS n_days, max_wait_days
  FROM report_period
),
fund AS (                       -- среднее по дням число экземпляров книги в фонде (N_b)
  SELECT e.book_id,
         SUM(GREATEST(0, DATEDIFF(LEAST(COALESCE(c.withdrawn_date, per.d2 + INTERVAL 1 DAY), per.d2 + INTERVAL 1 DAY),
                                  GREATEST(c.acquired_date, per.d1)))) / MAX(per.n_days) AS avg_copies
  FROM copy c
  JOIN edition e ON e.edition_id = c.edition_id
  CROSS JOIN per
  GROUP BY e.book_id
),
lo AS (                         -- выдачи за период (L_b) и уникальные читатели
  SELECT e.book_id, COUNT(*) AS loans, COUNT(DISTINCT l.reader_id) AS readers
  FROM loan l
  JOIN copy c    ON c.copy_id = l.copy_id
  JOIN edition e ON e.edition_id = c.edition_id
  CROSS JOIN per
  WHERE l.issue_date BETWEEN per.d1 AND per.d2
  GROUP BY e.book_id
),
dur AS (                        -- средний срок нахождения книги у читателя
  SELECT AVG(DATEDIFF(l.return_date, l.issue_date)) AS avg_days
  FROM loan l CROSS JOIN per
  WHERE l.return_date IS NOT NULL AND l.return_date <= per.d2      -- возврат известен на конец периода
    AND l.issue_date BETWEEN per.d1 AND per.d2
),
q AS (                         -- очередь на конец периода
  SELECT r.book_id, COUNT(*) AS queue
  FROM reservation r CROSS JOIN per
  WHERE r.created_on <= per.d2 AND (r.closed_on IS NULL OR r.closed_on > per.d2)
  GROUP BY r.book_id
),
rv AS (
  SELECT r.book_id, COUNT(*) AS n_scores, AVG(r.score) AS avg_score
  FROM review r CROSS JOIN per WHERE r.reviewed_on <= per.d2
  GROUP BY r.book_id
),
au AS (
  SELECT ba.book_id,
         GROUP_CONCAT(CONCAT(a.last_name, IFNULL(CONCAT(' ', LEFT(a.first_name, 1), '.'), ''))
                      ORDER BY ba.author_position SEPARATOR ', ') AS authors
  FROM book_author ba JOIN author a ON a.author_id = ba.author_id
  GROUP BY ba.book_id
),
now_c AS (                     -- экземпляры в фонде на конец периода
  SELECT e.book_id, COUNT(*) AS copies_now
  FROM copy c JOIN edition e ON e.edition_id = c.edition_id CROSS JOIN per
  WHERE c.acquired_date <= per.d2 AND (c.withdrawn_date IS NULL OR c.withdrawn_date > per.d2)
  GROUP BY e.book_id
)
SELECT b.book_id, b.title, au.authors, g.name AS genre,
       COALESCE(lo.loans, 0)                                   AS loans,
       COALESCE(lo.readers, 0)                                 AS readers,
       ROUND(f.avg_copies, 2)                                  AS avg_copies,
       COALESCE(now_c.copies_now, 0)                           AS copies_now,
       f.avg_copies >= 0.25                                    AS in_rating,
       IF(f.avg_copies >= 0.25, ROUND(COALESCE(lo.loans, 0) / f.avg_copies, 1), NULL) AS turnover,
       COALESCE(q.queue, 0)                                    AS queue,
       COALESCE(rv.n_scores, 0)                                AS n_scores,
       IF(rv.n_scores >= 5, ROUND(rv.avg_score, 2), NULL)      AS avg_score,
       IF(f.avg_copies >= 0.25,
          RANK() OVER (PARTITION BY f.avg_copies >= 0.25 ORDER BY COALESCE(lo.loans, 0) DESC), NULL) AS rank_loans,
       IF(f.avg_copies >= 0.25,
          RANK() OVER (PARTITION BY f.avg_copies >= 0.25 ORDER BY COALESCE(lo.loans, 0) / f.avg_copies DESC), NULL) AS rank_turnover,
       GREATEST(0, CEIL(COALESCE(q.queue, 0) * ROUND(dur.avg_days, 1) / per.max_wait_days)
                   - COALESCE(now_c.copies_now, 0))            AS extra_copies
FROM book b
JOIN fund f        ON f.book_id = b.book_id
JOIN book_genre bg ON bg.book_id = b.book_id AND bg.is_primary = 1
JOIN genre g       ON g.genre_id = bg.genre_id
LEFT JOIN au       ON au.book_id = b.book_id
LEFT JOIN lo       ON lo.book_id = b.book_id
LEFT JOIN q        ON q.book_id = b.book_id
LEFT JOIN rv       ON rv.book_id = b.book_id
LEFT JOIN now_c    ON now_c.book_id = b.book_id
CROSS JOIN dur
CROSS JOIN per
WHERE f.avg_copies > 0;         -- книга была в фонде хотя бы день периода

-- Места 1-10 по выдачам (с равными местами книг может быть больше десяти; на тестовых данных 13)
SELECT title, authors, loans, readers, avg_copies, turnover, queue, rank_loans, rank_turnover
FROM v_book_stats
WHERE rank_loans <= 10
ORDER BY rank_loans, turnover DESC;

-- ---------------------------------------------------------------------
-- Q2. Популярность авторов (выдача книги соавторов засчитывается каждому)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_author_stats AS
WITH per AS (SELECT start_date AS d1, end_date AS d2 FROM report_period),
lo AS (
  SELECT l.loan_id, l.reader_id, e.book_id
  FROM loan l
  JOIN copy c    ON c.copy_id = l.copy_id
  JOIN edition e ON e.edition_id = c.edition_id
  CROSS JOIN per
  WHERE l.issue_date BETWEEN per.d1 AND per.d2
)
SELECT a.author_id,
       CONCAT_WS(' ', a.last_name, a.first_name)                       AS author,
       (SELECT COUNT(*) FROM book_author x WHERE x.author_id = a.author_id) AS books_total,
       COUNT(DISTINCT lo.book_id)                                      AS books_read,
       COUNT(lo.loan_id)                                               AS loans,
       COUNT(DISTINCT lo.reader_id)                                    AS readers,
       ROUND(COUNT(lo.loan_id) / COUNT(DISTINCT lo.book_id), 1)        AS loans_per_book,
       RANK() OVER (ORDER BY COUNT(lo.loan_id) DESC)                   AS rnk
FROM author a
JOIN book_author ba ON ba.author_id = a.author_id
JOIN lo             ON lo.book_id = ba.book_id
WHERE a.last_name <> 'Автор не указан'
GROUP BY a.author_id, a.last_name, a.first_name;

SELECT author, books_total, books_read, loans, readers, loans_per_book, rnk
FROM v_author_stats ORDER BY loans DESC LIMIT 10;

-- ---------------------------------------------------------------------
-- Q3. Жанры: доля в выдачах, доля в фонде и коэффициент использования
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_genre_stats AS
WITH per AS (SELECT start_date AS d1, end_date AS d2, DATEDIFF(end_date, start_date) + 1 AS n_days FROM report_period),
gl AS (
  SELECT bg.genre_id, COUNT(*) AS loans
  FROM loan l
  JOIN copy c        ON c.copy_id = l.copy_id
  JOIN edition e     ON e.edition_id = c.edition_id
  JOIN book_genre bg ON bg.book_id = e.book_id AND bg.is_primary = 1
  CROSS JOIN per
  WHERE l.issue_date BETWEEN per.d1 AND per.d2
  GROUP BY bg.genre_id
),
gf AS (
  SELECT bg.genre_id,
         SUM(GREATEST(0, DATEDIFF(LEAST(COALESCE(c.withdrawn_date, per.d2 + INTERVAL 1 DAY), per.d2 + INTERVAL 1 DAY),
                                  GREATEST(c.acquired_date, per.d1)))) / MAX(per.n_days) AS avg_copies
  FROM copy c
  JOIN edition e     ON e.edition_id = c.edition_id
  JOIN book_genre bg ON bg.book_id = e.book_id AND bg.is_primary = 1
  CROSS JOIN per
  GROUP BY bg.genre_id
)
SELECT g.name AS genre,
       COALESCE(gl.loans, 0)                                                AS loans,
       ROUND(100 * COALESCE(gl.loans, 0) / SUM(COALESCE(gl.loans, 0)) OVER (), 1) AS loan_share,
       ROUND(gf.avg_copies, 1)                                              AS avg_copies,
       ROUND(100 * gf.avg_copies / SUM(gf.avg_copies) OVER (), 1)           AS fund_share,
       ROUND((COALESCE(gl.loans, 0) / SUM(COALESCE(gl.loans, 0)) OVER ())
             / (gf.avg_copies / SUM(gf.avg_copies) OVER ()), 2)             AS k_use,
       ROUND(COALESCE(gl.loans, 0) / gf.avg_copies, 1)                      AS turnover
FROM genre g
JOIN gf      ON gf.genre_id = g.genre_id
LEFT JOIN gl ON gl.genre_id = g.genre_id;

SELECT * FROM v_genre_stats ORDER BY k_use DESC;

-- ---------------------------------------------------------------------
-- Q4. Динамика выдач по месяцам и сравнение с тем же месяцем прошлого года
-- ---------------------------------------------------------------------
WITH m AS (
  SELECT DATE_FORMAT(l.issue_date, '%Y-%m') AS ym, COUNT(*) AS loans
  FROM loan l JOIN report_period p ON l.issue_date <= p.end_date
  GROUP BY ym
)
SELECT ym, loans,
       LAG(loans, 12) OVER w                                                   AS loans_year_ago,
       ROUND(100 * (loans - LAG(loans, 12) OVER w) / LAG(loans, 12) OVER w, 1) AS yoy_pct
FROM m
WINDOW w AS (ORDER BY ym)
ORDER BY ym;

-- Помесячные выдачи в разрезе жанра и категории читателя (источник для графика дашборда)
CREATE OR REPLACE VIEW v_loan_monthly AS
SELECT CAST(DATE_FORMAT(l.issue_date, '%Y-%m-01') AS DATE) AS month_start,
       g.name  AS genre,
       rc.name AS reader_category,
       COUNT(*) AS loans
FROM loan l
JOIN copy c             ON c.copy_id = l.copy_id
JOIN edition e          ON e.edition_id = c.edition_id
JOIN book_genre bg      ON bg.book_id = e.book_id AND bg.is_primary = 1
JOIN genre g            ON g.genre_id = bg.genre_id
JOIN reader r           ON r.reader_id = l.reader_id
JOIN reader_category rc ON rc.category_id = r.category_id
JOIN report_period p    ON l.issue_date <= p.end_date
GROUP BY month_start, g.name, rc.name;

-- ---------------------------------------------------------------------
-- Q5. Оценки читателей, поставленные до конца периода
-- ---------------------------------------------------------------------
-- Q5а. Общий итог: число оценок и средний балл (на тестовых данных на 31.10.2026: 612 и 3,90)
SELECT COUNT(*) AS n_scores, ROUND(AVG(r.score), 2) AS avg_score
FROM review r JOIN report_period p ON r.reviewed_on <= p.end_date;

-- Q5б. Рейтинг книг, у которых не меньше пяти оценок
SELECT b.title,
       COUNT(*)                                  AS n_scores,
       ROUND(AVG(r.score), 2)                    AS avg_score,
       RANK() OVER (ORDER BY AVG(r.score) DESC)  AS rnk
FROM review r
JOIN book b          ON b.book_id = r.book_id
JOIN report_period p ON r.reviewed_on <= p.end_date
GROUP BY b.book_id, b.title
HAVING COUNT(*) >= 5
ORDER BY avg_score DESC, n_scores DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- Q6. Нехватка экземпляров: обращаемость не ниже половины предельной или очередь от двух броней
--     Предельная обращаемость = длина периода / средний срок выдачи.
--     К закупке: by_queue – по формуле 2 для книг с очередью (столбец extra_copies),
--     by_turnover – 1 экз., если обращаемость выше 3/4 предельной, а формула 2 докупки не дала.
--     est_cost – ориентировочная стоимость по средней цене экземпляра в фонде.
--     На тестовых данных: by_queue = 13, by_turnover = 4, всего 17 экз.; средняя цена 731 руб., около 12,4 тыс. руб.
-- ---------------------------------------------------------------------
WITH lim AS (
  SELECT (DATEDIFF(p.end_date, p.start_date) + 1) / AVG(DATEDIFF(l.return_date, l.issue_date)) AS max_turnover
  FROM loan l CROSS JOIN report_period p
  WHERE l.return_date IS NOT NULL AND l.return_date <= p.end_date
    AND l.issue_date BETWEEN p.start_date AND p.end_date
  GROUP BY p.start_date, p.end_date
),
pr AS (SELECT AVG(c.price) AS avg_price
       FROM copy c JOIN report_period p ON c.acquired_date <= p.end_date
       WHERE c.price IS NOT NULL),
d AS (
  SELECT v.title, v.genre, v.loans, v.copies_now, v.turnover, v.queue,
         v.extra_copies                                                         AS by_queue,
         IF(v.extra_copies = 0 AND v.turnover > lim.max_turnover * 0.75, 1, 0)  AS by_turnover,
         v.rank_loans, v.rank_turnover
  FROM v_book_stats v CROSS JOIN lim
  WHERE v.turnover >= lim.max_turnover / 2      -- только книги рейтинга (у остальных turnover = NULL)
     OR v.queue >= 2                           -- очередь проверяется по всему каталогу
)
SELECT d.*, d.by_queue + d.by_turnover AS to_buy,
       ROUND((d.by_queue + d.by_turnover) * pr.avg_price) AS est_cost
FROM d CROSS JOIN pr
ORDER BY to_buy DESC, d.turnover DESC;

-- ---------------------------------------------------------------------
-- Q7. Невостребованные экземпляры: весь период в фонде и ни одной выдачи
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_unused_copies AS
SELECT c.inventory_no, b.title, g.name AS genre, e.pub_year, c.acquired_date,
       (SELECT MAX(l2.issue_date) FROM loan l2
        WHERE l2.copy_id = c.copy_id AND l2.issue_date <= p.end_date) AS last_loan
FROM copy c
JOIN edition e     ON e.edition_id = c.edition_id
JOIN book b        ON b.book_id = e.book_id
JOIN book_genre bg ON bg.book_id = b.book_id AND bg.is_primary = 1
JOIN genre g       ON g.genre_id = bg.genre_id
CROSS JOIN report_period p
WHERE c.acquired_date <= p.start_date
  AND (c.withdrawn_date IS NULL OR c.withdrawn_date > p.end_date)
  AND NOT EXISTS (SELECT 1 FROM loan l
                  WHERE l.copy_id = c.copy_id AND l.issue_date BETWEEN p.start_date AND p.end_date);

SELECT genre, COUNT(*) AS unused_copies, SUM(last_loan IS NULL) AS never_loaned
FROM v_unused_copies GROUP BY genre ORDER BY unused_copies DESC;

-- ---------------------------------------------------------------------
-- Q8. Заявленные и фактические интересы: какая доля читателей, отметивших жанр,
--     действительно брала книги этого жанра (среди тех, кто вообще брал книги в периоде)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_interest_conversion AS
WITH per AS (SELECT start_date AS d1, end_date AS d2 FROM report_period),
act AS (
  SELECT DISTINCT l.reader_id, bg.genre_id
  FROM loan l
  JOIN copy c        ON c.copy_id = l.copy_id
  JOIN edition e     ON e.edition_id = c.edition_id
  JOIN book_genre bg ON bg.book_id = e.book_id
  CROSS JOIN per
  WHERE l.issue_date BETWEEN per.d1 AND per.d2
),
ar AS (
  SELECT DISTINCT l.reader_id FROM loan l CROSS JOIN per WHERE l.issue_date BETWEEN per.d1 AND per.d2
)
SELECT g.name AS genre,
       COUNT(*)                                                AS declared,
       SUM(act.reader_id IS NOT NULL)                          AS borrowed,
       ROUND(100 * SUM(act.reader_id IS NOT NULL) / COUNT(*), 1) AS conversion_pct
FROM reader_genre rg
JOIN ar       ON ar.reader_id = rg.reader_id
JOIN genre g  ON g.genre_id = rg.genre_id
LEFT JOIN act ON act.reader_id = rg.reader_id AND act.genre_id = rg.genre_id
JOIN report_period p ON rg.noted_on <= p.end_date     -- анкета заполнена до конца периода
GROUP BY g.genre_id, g.name;

SELECT * FROM v_interest_conversion ORDER BY conversion_pct;
