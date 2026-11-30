-- =====================================================================
-- 02_load.sql  Загрузка и очистка выгрузки старой системы (схема ELT)
-- Перед запуском: SET GLOBAL local_infile = 1;
-- клиент подключается с параметром --local-infile=1
-- (в MySQL Workbench: Advanced -> Others: OPT_LOCAL_INFILE=1).
-- Пути к CSV указаны относительно каталога запуска клиента; при необходимости
-- замените их на полные, например 'C:/library/data/catalog.csv'.
-- Формат файлов: UTF-8, разделитель «;», концы строк LF ('\n'). Если файлы
-- сохранены с концами строк Windows, укажите LINES TERMINATED BY '\r\n'.
-- =====================================================================
USE library;
SET NAMES utf8mb4;
SET SQL_SAFE_UPDATES = 0;   -- в Workbench иначе запрещены UPDATE без условия по ключу

-- ---------- 1. Промежуточные таблицы: все поля строковые, данные «как есть» ----------
DROP TABLE IF EXISTS stg_catalog, stg_authors, stg_book_authors, stg_book_genres, stg_readers,
                     stg_interests, stg_loans, stg_reservations, stg_reviews, etl_reject;

CREATE TABLE etl_reject (                 -- журнал строк, которые нельзя загрузить
  reject_id INT AUTO_INCREMENT PRIMARY KEY,
  source    VARCHAR(20)  NOT NULL,
  row_no    INT          NOT NULL,
  reason    VARCHAR(200) NOT NULL
);
CREATE TABLE stg_authors (
  row_no INT AUTO_INCREMENT PRIMARY KEY,
  author_no VARCHAR(10), last_name VARCHAR(100), first_name VARCHAR(100), patronymic VARCHAR(100),
  birth_year VARCHAR(10), country VARCHAR(100)
);
CREATE TABLE stg_book_authors (
  row_no INT AUTO_INCREMENT PRIMARY KEY,
  record_no VARCHAR(10), author_no VARCHAR(10), position VARCHAR(5)
);
CREATE TABLE stg_book_genres (
  row_no INT AUTO_INCREMENT PRIMARY KEY,
  record_no VARCHAR(10), genre VARCHAR(100), is_main VARCHAR(5)
);
CREATE TABLE stg_catalog (
  row_no INT AUTO_INCREMENT PRIMARY KEY,
  record_no VARCHAR(10), title VARCHAR(300), first_pub_year VARCHAR(10), publisher VARCHAR(200),
  city VARCHAR(100), pub_year VARCHAR(10), isbn VARCHAR(40), pages VARCHAR(10), inventory_no VARCHAR(30),
  acquired VARCHAR(20), price VARCHAR(20), status VARCHAR(30), withdrawn VARCHAR(20), withdraw_reason VARCHAR(30)
);
CREATE TABLE stg_readers (
  row_no INT AUTO_INCREMENT PRIMARY KEY,
  card_number VARCHAR(30), last_name VARCHAR(60), first_name VARCHAR(60), patronymic VARCHAR(60),
  birth_date VARCHAR(20), email VARCHAR(150), phone VARCHAR(40), category VARCHAR(60),
  registered_on VARCHAR(20), closed_on VARCHAR(20)
);
CREATE TABLE stg_interests (
  row_no INT AUTO_INCREMENT PRIMARY KEY,
  card_number VARCHAR(30), genre VARCHAR(100), noted_on VARCHAR(20)
);
CREATE TABLE stg_loans (
  row_no INT AUTO_INCREMENT PRIMARY KEY,
  inventory_no VARCHAR(30), card_number VARCHAR(30), issue_date VARCHAR(20), due_date VARCHAR(20),
  return_date VARCHAR(20), lost_on VARCHAR(20), renewals VARCHAR(5)
);
CREATE TABLE stg_reservations (
  row_no INT AUTO_INCREMENT PRIMARY KEY,
  card_number VARCHAR(30), record_no VARCHAR(10), created_on VARCHAR(20), status VARCHAR(30), closed_on VARCHAR(20)
);
CREATE TABLE stg_reviews (
  row_no INT AUTO_INCREMENT PRIMARY KEY,
  card_number VARCHAR(30), record_no VARCHAR(10), score VARCHAR(5), reviewed_on VARCHAR(20)
);

-- ---------- 2. Загрузка CSV ----------
LOAD DATA LOCAL INFILE 'data/authors.csv' INTO TABLE stg_authors CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ';' OPTIONALLY ENCLOSED BY '"'
  LINES TERMINATED BY '\n' IGNORE 1 LINES
  (author_no, last_name, first_name, patronymic, birth_year, country);
LOAD DATA LOCAL INFILE 'data/book_authors.csv' INTO TABLE stg_book_authors CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ';' OPTIONALLY ENCLOSED BY '"'
  LINES TERMINATED BY '\n' IGNORE 1 LINES
  (record_no, author_no, position);
LOAD DATA LOCAL INFILE 'data/book_genres.csv' INTO TABLE stg_book_genres CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ';' OPTIONALLY ENCLOSED BY '"'
  LINES TERMINATED BY '\n' IGNORE 1 LINES
  (record_no, genre, is_main);
LOAD DATA LOCAL INFILE 'data/catalog.csv' INTO TABLE stg_catalog CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ';' OPTIONALLY ENCLOSED BY '"'
  LINES TERMINATED BY '\n' IGNORE 1 LINES
  (record_no, title, first_pub_year, publisher, city, pub_year, isbn, pages,
   inventory_no, acquired, price, status, withdrawn, withdraw_reason);
LOAD DATA LOCAL INFILE 'data/readers.csv' INTO TABLE stg_readers CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ';' OPTIONALLY ENCLOSED BY '"'
  LINES TERMINATED BY '\n' IGNORE 1 LINES
  (card_number, last_name, first_name, patronymic, birth_date, email, phone, category, registered_on, closed_on);
LOAD DATA LOCAL INFILE 'data/interests.csv' INTO TABLE stg_interests CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ';' OPTIONALLY ENCLOSED BY '"'
  LINES TERMINATED BY '\n' IGNORE 1 LINES
  (card_number, genre, noted_on);
LOAD DATA LOCAL INFILE 'data/loans.csv' INTO TABLE stg_loans CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ';' OPTIONALLY ENCLOSED BY '"'
  LINES TERMINATED BY '\n' IGNORE 1 LINES
  (inventory_no, card_number, issue_date, due_date, return_date, lost_on, renewals);
LOAD DATA LOCAL INFILE 'data/reservations.csv' INTO TABLE stg_reservations CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ';' OPTIONALLY ENCLOSED BY '"'
  LINES TERMINATED BY '\n' IGNORE 1 LINES
  (card_number, record_no, created_on, status, closed_on);
LOAD DATA LOCAL INFILE 'data/reviews.csv' INTO TABLE stg_reviews CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ';' OPTIONALLY ENCLOSED BY '"'
  LINES TERMINATED BY '\n' IGNORE 1 LINES
  (card_number, record_no, score, reviewed_on);

-- ---------- 3. Очистка прямо в промежуточных таблицах ----------
-- 3.1 Каталог: пробелы в названиях, приставка «Издательство», сокращения городов
UPDATE stg_catalog SET title = TRIM(REGEXP_REPLACE(title, ' {2,}', ' '));
UPDATE stg_catalog SET publisher = TRIM(REPLACE(publisher, 'Издательство ', ''));
-- пробелы по краям города, иначе 'Москва ' и 'Москва' дали бы два издательства
UPDATE stg_catalog SET city = TRIM(city);
UPDATE stg_catalog SET city = 'Москва'          WHERE TRIM(city) = 'М.';
UPDATE stg_catalog SET city = 'Санкт-Петербург' WHERE TRIM(city) = 'СПб.';
UPDATE stg_catalog SET city = 'Ленинград'       WHERE TRIM(city) = 'Л.';

-- 3.2 ISBN: убираем «ISBN», дефисы и пробелы; остаться должно ровно 13 цифр
UPDATE stg_catalog SET isbn = REPLACE(REPLACE(REPLACE(isbn, 'ISBN', ''), '-', ''), ' ', '');
INSERT INTO etl_reject (source, row_no, reason)
SELECT 'catalog', row_no, 'ISBN неверной длины (строка загружена, ISBN взят из других строк издания)'
FROM stg_catalog WHERE isbn REGEXP '^[0-9]+$' AND CHAR_LENGTH(isbn) <> 13;
UPDATE stg_catalog SET isbn = NULL WHERE NOT isbn REGEXP '^[0-9]{13}$';   -- «б/н», пусто, неверная длина
-- строке без ISBN передаётся ISBN других экземпляров той же книги, издательства и года,
-- если у них он один; если ISBN нет совсем или их несколько, строка остаётся без ISBN
UPDATE stg_catalog c
JOIN (SELECT record_no, publisher, city, pub_year, MIN(isbn) AS isbn
      FROM stg_catalog WHERE isbn IS NOT NULL
      GROUP BY record_no, publisher, city, pub_year
      HAVING COUNT(DISTINCT isbn) = 1) x
  ON x.record_no = c.record_no AND x.publisher = c.publisher AND x.city = c.city AND x.pub_year = c.pub_year
SET c.isbn = x.isbn
WHERE c.isbn IS NULL;

-- 3.3 Цена с запятой; дата поступления иногда записана как ГГГГ-ММ-ДД
UPDATE stg_catalog SET price = REPLACE(price, ',', '.');
UPDATE stg_catalog SET acquired = DATE_FORMAT(STR_TO_DATE(acquired, '%Y-%m-%d'), '%d.%m.%Y')
WHERE acquired LIKE '____-__-__';

-- 3.4 Жанры: сокращения старой системы (регистр букв не важен благодаря сравнению *_ci)
UPDATE stg_book_genres SET genre = 'Научно-популярная литература' WHERE TRIM(genre) = 'Научпоп';
UPDATE stg_book_genres SET genre = 'Детская литература'           WHERE TRIM(genre) = 'Детская';
UPDATE stg_interests   SET genre = 'Научно-популярная литература' WHERE TRIM(genre) = 'Научпоп';
UPDATE stg_interests   SET genre = 'Детская литература'           WHERE TRIM(genre) = 'Детская';

-- 3.5 Номер билета к виду Ч-000123: «Ч-123», «ч-000123», «Ч000123», « Ч-000123 »
UPDATE stg_readers      SET card_number = CONCAT('Ч-', LPAD(REPLACE(REPLACE(UPPER(TRIM(card_number)), 'Ч-', ''), 'Ч', ''), 6, '0'));
UPDATE stg_interests    SET card_number = CONCAT('Ч-', LPAD(REPLACE(REPLACE(UPPER(TRIM(card_number)), 'Ч-', ''), 'Ч', ''), 6, '0'));
UPDATE stg_loans        SET card_number = CONCAT('Ч-', LPAD(REPLACE(REPLACE(UPPER(TRIM(card_number)), 'Ч-', ''), 'Ч', ''), 6, '0'));
UPDATE stg_reservations SET card_number = CONCAT('Ч-', LPAD(REPLACE(REPLACE(UPPER(TRIM(card_number)), 'Ч-', ''), 'Ч', ''), 6, '0'));
UPDATE stg_reviews      SET card_number = CONCAT('Ч-', LPAD(REPLACE(REPLACE(UPPER(TRIM(card_number)), 'Ч-', ''), 'Ч', ''), 6, '0'));

-- 3.6 Читатели: e-mail строчными буквами, телефон к виду +79991234567
UPDATE stg_readers SET email = LOWER(TRIM(email));
UPDATE stg_readers
SET phone = CONCAT('+7', RIGHT(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(phone, ' ', ''), '-', ''), '(', ''), ')', ''), '+', ''), 10))
WHERE phone <> '';

-- 3.7 Выдачи: даты к виду ГГГГ-ММ-ДД (часть строк записана как ДД.ММ.ГГГГ)
UPDATE stg_loans SET issue_date  = DATE_FORMAT(STR_TO_DATE(issue_date,  '%d.%m.%Y'), '%Y-%m-%d') WHERE issue_date  LIKE '__.__.____';
UPDATE stg_loans SET due_date    = DATE_FORMAT(STR_TO_DATE(due_date,    '%d.%m.%Y'), '%Y-%m-%d') WHERE due_date    LIKE '__.__.____';
UPDATE stg_loans SET return_date = DATE_FORMAT(STR_TO_DATE(return_date, '%d.%m.%Y'), '%Y-%m-%d') WHERE return_date LIKE '__.__.____';
UPDATE stg_loans SET lost_on     = DATE_FORMAT(STR_TO_DATE(lost_on,     '%d.%m.%Y'), '%Y-%m-%d') WHERE lost_on     LIKE '__.__.____';

-- ---------- 4. Каталог в рабочие таблицы ----------
-- номера записей старой системы сохраняются как author_id и book_id: на них ссылаются связи, брони и оценки
INSERT INTO author (author_id, last_name, first_name, patronymic, birth_year, country)
SELECT author_no, TRIM(last_name), NULLIF(TRIM(first_name), ''),
       NULLIF(TRIM(patronymic), ''), NULLIF(birth_year, ''),
       NULLIF(TRIM(country), '')
FROM stg_authors ORDER BY author_no + 0;

INSERT INTO publisher (name, city)
SELECT publisher, city FROM stg_catalog
GROUP BY publisher, city ORDER BY MIN(row_no);

INSERT INTO book (book_id, title, first_pub_year)
SELECT record_no, MIN(title), MIN(NULLIF(first_pub_year, ''))
FROM stg_catalog GROUP BY record_no ORDER BY record_no + 0;

INSERT INTO book_author (book_id, author_id, author_position)
SELECT record_no, author_no, position FROM stg_book_authors;

INSERT INTO book_genre (book_id, genre_id, is_primary)
SELECT s.record_no, g.genre_id, IF(s.is_main = 'да', 1, 0)
FROM stg_book_genres s JOIN genre g ON g.name = TRIM(s.genre);

-- издание = номер записи + издательство + год + ISBN: два издания одного года с разными ISBN
-- (например, в твёрдой и мягкой обложке) остаются разными; строки без ISBN образуют своё издание
INSERT INTO edition (book_id, publisher_id, isbn, pub_year, pages)
SELECT c.record_no, p.publisher_id, c.isbn, c.pub_year,
       MAX(NULLIF(c.pages, '') + 0)   -- + 0: страницы сравниваются как числа
FROM stg_catalog c
JOIN publisher p ON p.name = c.publisher AND p.city = c.city
GROUP BY c.record_no, p.publisher_id, c.pub_year, c.isbn
ORDER BY c.record_no + 0, MIN(c.row_no);

INSERT INTO copy (edition_id, inventory_no, acquired_date, price, status, withdrawn_date, withdraw_reason)
SELECT e.edition_id, TRIM(c.inventory_no),
       STR_TO_DATE(c.acquired, '%d.%m.%Y'),
       NULLIF(c.price, ''),
       CASE c.status WHEN 'в фонде' THEN 'available' WHEN 'в ремонте' THEN 'repair' ELSE 'withdrawn' END,
       STR_TO_DATE(NULLIF(c.withdrawn, ''), '%d.%m.%Y'),
       CASE c.withdraw_reason WHEN 'ветхость' THEN 'worn' WHEN 'утеря' THEN 'lost' WHEN 'устарел' THEN 'outdated' END
FROM stg_catalog c
JOIN publisher p ON p.name = c.publisher AND p.city = c.city
JOIN edition e ON e.book_id = c.record_no AND e.publisher_id = p.publisher_id AND e.pub_year = c.pub_year
              AND e.isbn <=> c.isbn                  -- <=> сравнивает и NULL
ORDER BY TRIM(c.inventory_no);

-- ---------- 5. Читатели и интересы ----------
INSERT INTO reader (card_number, last_name, first_name, patronymic, birth_date, email, phone,
                    category_id, registered_on, closed_on)
SELECT s.card_number, TRIM(s.last_name), TRIM(s.first_name),
       NULLIF(TRIM(s.patronymic), ''),
       STR_TO_DATE(NULLIF(s.birth_date, ''), '%d.%m.%Y'), NULLIF(s.email, ''), NULLIF(s.phone, ''),
       rc.category_id, STR_TO_DATE(s.registered_on, '%d.%m.%Y'), STR_TO_DATE(NULLIF(s.closed_on, ''), '%d.%m.%Y')
FROM stg_readers s
JOIN reader_category rc ON rc.name = TRIM(s.category)
ORDER BY s.card_number;

INSERT INTO reader_genre (reader_id, genre_id, noted_on)
SELECT r.reader_id, g.genre_id, STR_TO_DATE(s.noted_on, '%d.%m.%Y')
FROM stg_interests s
JOIN reader r ON r.card_number = s.card_number
JOIN genre g  ON g.name = TRIM(s.genre);

-- ---------- 6. Выдачи ----------
-- строка, которую нельзя загрузить, попадает в журнал один раз (по первой
-- найденной причине), поэтому сверка «в файле = отклонено + повторы +
-- загружено» не может разойтись
INSERT INTO etl_reject (source, row_no, reason)
SELECT 'loans', s.row_no,
       CASE WHEN TRIM(s.inventory_no) NOT IN (SELECT inventory_no FROM copy)
              THEN 'экземпляр не найден в каталоге'
            WHEN s.card_number NOT IN (SELECT card_number FROM reader)
              THEN 'читатель не найден'
            ELSE 'дата возврата раньше даты выдачи' END
FROM stg_loans s
WHERE TRIM(s.inventory_no) NOT IN (SELECT inventory_no FROM copy)
   OR s.card_number NOT IN (SELECT card_number FROM reader)
   OR (s.return_date <> '' AND s.return_date < s.issue_date);

-- одинаковые строки (повторная выгрузка) склеиваются через DISTINCT
INSERT INTO loan (copy_id, reader_id, issue_date, due_date, return_date, lost_on, renewal_count)
SELECT DISTINCT c.copy_id, r.reader_id, s.issue_date, s.due_date,
       NULLIF(s.return_date, ''), NULLIF(s.lost_on, ''), s.renewals
FROM stg_loans s
JOIN copy c   ON c.inventory_no = TRIM(s.inventory_no)
JOIN reader r ON r.card_number  = s.card_number
WHERE s.row_no NOT IN (SELECT row_no FROM etl_reject WHERE source = 'loans')
ORDER BY s.issue_date, c.copy_id;

-- ---------- 7. Брони и оценки ----------
INSERT INTO reservation (reader_id, book_id, created_on, status, closed_on)
SELECT r.reader_id, s.record_no, STR_TO_DATE(s.created_on, '%d.%m.%Y'),
       CASE s.status WHEN 'активна' THEN 'active' WHEN 'выдана' THEN 'fulfilled'
                     WHEN 'отменена' THEN 'cancelled' ELSE 'expired' END,
       STR_TO_DATE(NULLIF(s.closed_on, ''), '%d.%m.%Y')
FROM stg_reservations s
JOIN reader r ON r.card_number = s.card_number
ORDER BY STR_TO_DATE(s.created_on, '%d.%m.%Y'), r.reader_id, s.record_no + 0;

INSERT INTO etl_reject (source, row_no, reason)
SELECT 'reviews', row_no, 'оценка вне шкалы 1-5'
FROM stg_reviews WHERE score NOT IN ('1', '2', '3', '4', '5');

INSERT INTO review (reader_id, book_id, score, reviewed_on)
SELECT r.reader_id, s.record_no, s.score, STR_TO_DATE(s.reviewed_on, '%d.%m.%Y')
FROM stg_reviews s
JOIN reader r ON r.card_number = s.card_number
WHERE s.score IN ('1', '2', '3', '4', '5');

-- ---------- 8. Сверка: строк в файле = отклонено + повторы + загружено ----------
SELECT 'loans.csv' AS file,
       (SELECT COUNT(*) FROM stg_loans)                         AS rows_in_file,
       (SELECT COUNT(*) FROM etl_reject WHERE source = 'loans') AS rejected,
       (SELECT COUNT(*) FROM loan)                              AS loaded
UNION ALL SELECT 'reviews.csv', (SELECT COUNT(*) FROM stg_reviews),
                 (SELECT COUNT(*) FROM etl_reject WHERE source = 'reviews'), (SELECT COUNT(*) FROM review)
UNION ALL SELECT 'catalog.csv',      (SELECT COUNT(*) FROM stg_catalog),      0, (SELECT COUNT(*) FROM copy)
UNION ALL SELECT 'authors.csv',      (SELECT COUNT(*) FROM stg_authors),      0, (SELECT COUNT(*) FROM author)
UNION ALL SELECT 'book_authors.csv', (SELECT COUNT(*) FROM stg_book_authors), 0, (SELECT COUNT(*) FROM book_author)
UNION ALL SELECT 'book_genres.csv',  (SELECT COUNT(*) FROM stg_book_genres),  0, (SELECT COUNT(*) FROM book_genre)
UNION ALL SELECT 'readers.csv',      (SELECT COUNT(*) FROM stg_readers),      0, (SELECT COUNT(*) FROM reader)
UNION ALL SELECT 'interests.csv',    (SELECT COUNT(*) FROM stg_interests),    0, (SELECT COUNT(*) FROM reader_genre)
UNION ALL SELECT 'reservations.csv', (SELECT COUNT(*) FROM stg_reservations), 0, (SELECT COUNT(*) FROM reservation);

-- число повторов в выгрузке выдач (лишние копии одинаковых строк);
-- номер экземпляра сравнивается после TRIM, как при загрузке
SELECT SUM(n - 1) AS loan_duplicates
FROM (SELECT COUNT(*) AS n FROM stg_loans
      GROUP BY TRIM(inventory_no), card_number, issue_date, due_date,
               return_date, lost_on, renewals
      HAVING COUNT(*) > 1) d;

SELECT source, reason, COUNT(*) AS n FROM etl_reject GROUP BY source, reason;

-- ---------- 9. Обезличивание закрытых билетов ----------
-- активные брони закрытых билетов отменяются, как в процедуре close_reader:
-- иначе они навсегда остались бы в очереди и не давали выдать книгу другим
UPDATE reservation res JOIN reader r ON r.reader_id = res.reader_id
SET res.status = 'cancelled',
    res.closed_on = GREATEST(r.closed_on, res.created_on)
WHERE r.closed_on IS NOT NULL AND res.status = 'active';
DELETE FROM reader_genre WHERE reader_id IN (SELECT reader_id FROM reader WHERE closed_on IS NOT NULL);
UPDATE reader
SET card_number = CONCAT('X-', reader_id), last_name = 'Удалён', first_name = 'Удалён', patronymic = NULL,
    birth_date = NULL, email = NULL, phone = NULL
WHERE closed_on IS NOT NULL;

-- ---------- 10. Удаление промежуточных таблиц ----------
-- в них остаются исходные персональные данные выгрузки, поэтому после сверки они не хранятся
DROP TABLE stg_catalog, stg_authors, stg_book_authors, stg_book_genres, stg_readers,
           stg_interests, stg_loans, stg_reservations, stg_reviews;
