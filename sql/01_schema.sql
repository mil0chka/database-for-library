-- =====================================================================
-- 01_schema.sql  Создание структуры базы данных библиотеки (MySQL 8.4 LTS; работает на 8.0.18 и новее)
-- =====================================================================
DROP DATABASE IF EXISTS library;
CREATE DATABASE library
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_0900_ai_ci;   -- сравнение строк без учёта регистра
USE library;

-- ---------- Справочники ----------
CREATE TABLE reader_category (
  category_id INT AUTO_INCREMENT PRIMARY KEY,
  name        VARCHAR(60) NOT NULL,
  CONSTRAINT uq_category_name UNIQUE (name)
);

CREATE TABLE genre (
  genre_id INT AUTO_INCREMENT PRIMARY KEY,
  name     VARCHAR(60) NOT NULL,
  CONSTRAINT uq_genre_name UNIQUE (name)
);

CREATE TABLE author (
  author_id  INT AUTO_INCREMENT PRIMARY KEY,
  last_name  VARCHAR(60) NOT NULL,
  first_name VARCHAR(60) NULL,
  patronymic VARCHAR(60) NULL,
  birth_year SMALLINT    NULL,
  country    VARCHAR(60) NULL,
  INDEX idx_author_name (last_name, first_name),
  CONSTRAINT chk_author_birth CHECK (birth_year IS NULL OR birth_year BETWEEN 1000 AND 2025)
);

CREATE TABLE publisher (
  publisher_id INT AUTO_INCREMENT PRIMARY KEY,
  name         VARCHAR(120) NOT NULL,
  city         VARCHAR(60)  NOT NULL,
  CONSTRAINT uq_publisher UNIQUE (name, city)
);

-- ---------- Книга, издание, экземпляр ----------
CREATE TABLE book (
  book_id        INT AUTO_INCREMENT PRIMARY KEY,
  title          VARCHAR(255) NOT NULL,
  first_pub_year SMALLINT     NULL,
  INDEX idx_book_title (title),
  CONSTRAINT chk_book_year CHECK (first_pub_year IS NULL OR first_pub_year BETWEEN 800 AND 2100)
);

CREATE TABLE book_author (
  book_id         INT     NOT NULL,
  author_id       INT     NOT NULL,
  author_position TINYINT NOT NULL DEFAULT 1,
  PRIMARY KEY (book_id, author_id),
  CONSTRAINT fk_ba_book   FOREIGN KEY (book_id)   REFERENCES book (book_id)     ON DELETE RESTRICT,
  CONSTRAINT fk_ba_author FOREIGN KEY (author_id) REFERENCES author (author_id) ON DELETE RESTRICT,
  CONSTRAINT chk_ba_position CHECK (author_position >= 1)
);

CREATE TABLE book_genre (
  book_id         INT        NOT NULL,
  genre_id        INT        NOT NULL,
  is_primary      TINYINT(1) NOT NULL DEFAULT 0,
  -- равен book_id только у основного жанра; уникальный индекс не даёт отметить два основных
  primary_book_id INT GENERATED ALWAYS AS (IF(is_primary = 1, book_id, NULL)) STORED,
  PRIMARY KEY (book_id, genre_id),
  CONSTRAINT uq_book_primary_genre UNIQUE (primary_book_id),
  CONSTRAINT fk_bg_book  FOREIGN KEY (book_id)  REFERENCES book (book_id)   ON DELETE RESTRICT,
  CONSTRAINT fk_bg_genre FOREIGN KEY (genre_id) REFERENCES genre (genre_id) ON DELETE RESTRICT,
  CONSTRAINT chk_bg_primary CHECK (is_primary IN (0, 1))
);

CREATE TABLE edition (
  edition_id   INT AUTO_INCREMENT PRIMARY KEY,
  book_id      INT         NOT NULL,
  publisher_id INT         NOT NULL,
  isbn         CHAR(13)    NULL,          -- ISBN-13 без разделителей; у старых изданий отсутствует
  pub_year     SMALLINT    NOT NULL,
  pages        SMALLINT    NULL,
  CONSTRAINT uq_edition_isbn UNIQUE (isbn),
  CONSTRAINT fk_ed_book      FOREIGN KEY (book_id)      REFERENCES book (book_id)           ON DELETE RESTRICT,
  CONSTRAINT fk_ed_publisher FOREIGN KEY (publisher_id) REFERENCES publisher (publisher_id) ON DELETE RESTRICT,
  CONSTRAINT chk_ed_isbn  CHECK (isbn IS NULL OR isbn REGEXP '^[0-9]{13}$'),
  CONSTRAINT chk_ed_pages CHECK (pages IS NULL OR pages > 0)
);

CREATE TABLE copy (
  copy_id         INT AUTO_INCREMENT PRIMARY KEY,
  edition_id      INT          NOT NULL,
  inventory_no    VARCHAR(20)  NOT NULL,
  acquired_date   DATE         NOT NULL,
  price           DECIMAL(8,2) NULL,
  status          ENUM('available', 'repair', 'withdrawn') NOT NULL DEFAULT 'available',
  withdrawn_date  DATE         NULL,
  withdraw_reason ENUM('worn', 'lost', 'outdated') NULL,
  CONSTRAINT uq_copy_inventory UNIQUE (inventory_no),
  CONSTRAINT fk_copy_edition FOREIGN KEY (edition_id) REFERENCES edition (edition_id) ON DELETE RESTRICT,
  CONSTRAINT chk_copy_price  CHECK (price IS NULL OR price >= 0),
  CONSTRAINT chk_copy_dates  CHECK (withdrawn_date IS NULL OR withdrawn_date >= acquired_date),
  CONSTRAINT chk_copy_status CHECK ((status = 'withdrawn') = (withdrawn_date IS NOT NULL)),
  CONSTRAINT chk_copy_reason CHECK ((withdrawn_date IS NULL) = (withdraw_reason IS NULL))
);

-- ---------- Читатели ----------
CREATE TABLE reader (
  reader_id     INT AUTO_INCREMENT PRIMARY KEY,
  card_number   VARCHAR(20)  NOT NULL,
  last_name     VARCHAR(60)  NOT NULL,
  first_name    VARCHAR(60)  NOT NULL,
  patronymic    VARCHAR(60)  NULL,
  birth_date    DATE         NULL,
  email         VARCHAR(120) NULL,
  phone         VARCHAR(20)  NULL,
  category_id   INT          NOT NULL,
  registered_on DATE         NOT NULL,
  closed_on     DATE         NULL,
  CONSTRAINT uq_reader_card UNIQUE (card_number),
  CONSTRAINT fk_reader_category FOREIGN KEY (category_id) REFERENCES reader_category (category_id) ON DELETE RESTRICT,
  CONSTRAINT chk_reader_closed CHECK (closed_on IS NULL OR closed_on >= registered_on),
  CONSTRAINT chk_reader_birth  CHECK (birth_date IS NULL OR birth_date < registered_on)
);

CREATE TABLE reader_genre (
  reader_id INT  NOT NULL,
  genre_id  INT  NOT NULL,
  noted_on  DATE NOT NULL,
  PRIMARY KEY (reader_id, genre_id),
  CONSTRAINT fk_rg_reader FOREIGN KEY (reader_id) REFERENCES reader (reader_id) ON DELETE CASCADE,
  CONSTRAINT fk_rg_genre  FOREIGN KEY (genre_id)  REFERENCES genre (genre_id)   ON DELETE RESTRICT
);

-- ---------- Выдачи, брони, оценки ----------
CREATE TABLE loan (
  loan_id       INT AUTO_INCREMENT PRIMARY KEY,
  copy_id       INT     NOT NULL,
  reader_id     INT     NOT NULL,
  issue_date    DATE    NOT NULL,
  due_date      DATE    NOT NULL,
  return_date   DATE    NULL,
  lost_on       DATE    NULL,
  renewal_count TINYINT NOT NULL DEFAULT 0,
  -- равен copy_id, пока книга на руках; после возврата или утраты NULL
  open_copy_id  INT GENERATED ALWAYS AS (IF(return_date IS NULL AND lost_on IS NULL, copy_id, NULL)) STORED,
  CONSTRAINT uq_loan_open_copy UNIQUE (open_copy_id),
  CONSTRAINT fk_loan_copy   FOREIGN KEY (copy_id)   REFERENCES copy (copy_id)     ON DELETE RESTRICT,
  CONSTRAINT fk_loan_reader FOREIGN KEY (reader_id) REFERENCES reader (reader_id) ON DELETE RESTRICT,
  CONSTRAINT chk_loan_due     CHECK (due_date >= issue_date),
  CONSTRAINT chk_loan_return  CHECK (return_date IS NULL OR return_date >= issue_date),
  CONSTRAINT chk_loan_lost    CHECK (lost_on IS NULL OR lost_on >= issue_date),
  CONSTRAINT chk_loan_closed  CHECK (return_date IS NULL OR lost_on IS NULL),
  CONSTRAINT chk_loan_renewal CHECK (renewal_count BETWEEN 0 AND 2)
);

CREATE TABLE reservation (
  reservation_id   INT AUTO_INCREMENT PRIMARY KEY,
  reader_id        INT  NOT NULL,
  book_id          INT  NOT NULL,
  created_on       DATE NOT NULL,
  status           ENUM('active', 'fulfilled', 'cancelled', 'expired') NOT NULL DEFAULT 'active',
  closed_on        DATE NULL,
  -- равен reader_id только у активной брони: одна активная бронь читателя на книгу
  active_reader_id INT GENERATED ALWAYS AS (IF(status = 'active', reader_id, NULL)) STORED,
  CONSTRAINT uq_res_active UNIQUE (active_reader_id, book_id),
  CONSTRAINT fk_res_reader FOREIGN KEY (reader_id) REFERENCES reader (reader_id) ON DELETE RESTRICT,
  CONSTRAINT fk_res_book   FOREIGN KEY (book_id)   REFERENCES book (book_id)     ON DELETE RESTRICT,
  CONSTRAINT chk_res_closed CHECK ((status = 'active') = (closed_on IS NULL)),
  CONSTRAINT chk_res_dates  CHECK (closed_on IS NULL OR closed_on >= created_on)
);

CREATE TABLE review (
  reader_id   INT     NOT NULL,
  book_id     INT     NOT NULL,
  score       TINYINT NOT NULL,
  review_text TEXT    NULL,
  reviewed_on DATE    NOT NULL,
  PRIMARY KEY (reader_id, book_id),
  CONSTRAINT fk_review_reader FOREIGN KEY (reader_id) REFERENCES reader (reader_id) ON DELETE RESTRICT,
  CONSTRAINT fk_review_book   FOREIGN KEY (book_id)   REFERENCES book (book_id)     ON DELETE RESTRICT,
  CONSTRAINT chk_review_score CHECK (score BETWEEN 1 AND 5)
);

-- ---------- Значения справочников ----------
INSERT INTO reader_category (name) VALUES ('Учащийся'), ('Студент'), ('Работающий'), ('Пенсионер');
INSERT INTO genre (name) VALUES
  ('Русская классика'), ('Зарубежная классика'), ('Современная проза'), ('Детектив'),
  ('Фантастика'), ('Фэнтези'), ('Поэзия'), ('Детская литература'),
  ('Научно-популярная литература'), ('История и биографии'),
  ('Психология и саморазвитие'), ('Любовный роман');
