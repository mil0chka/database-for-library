-- =====================================================================
-- 06_security.sql  Роли и пользователи (разграничение доступа)
-- Пароли ниже учебные: перед реальным использованием замените их.
-- =====================================================================
USE library;

DROP USER IF EXISTS 'abonement'@'localhost', 'catalog'@'localhost', 'datalens'@'%';
DROP ROLE IF EXISTS role_librarian, role_cataloger, role_analyst, role_admin;
CREATE ROLE role_librarian, role_cataloger, role_analyst, role_admin;

-- Администратор базы (роль назначается сотруднику, который сопровождает базу:
-- GRANT role_admin TO 'имя'@'localhost';)
GRANT ALL PRIVILEGES ON library.* TO role_admin;

-- Абонемент: читатели, выдачи, брони и оценки; удалять выдачи и читателей нельзя
GRANT SELECT ON library.* TO role_librarian;
-- права на столбцы читателя без closed_on: закрыть билет, не обезличив данные, нельзя
GRANT INSERT (card_number, last_name, first_name, patronymic, birth_date, email, phone, category_id, registered_on)
      ON library.reader TO role_librarian;
GRANT UPDATE (card_number, last_name, first_name, patronymic, birth_date, email, phone, category_id)
      ON library.reader TO role_librarian;
GRANT INSERT, DELETE ON library.reader_genre TO role_librarian;
GRANT INSERT, UPDATE ON library.loan         TO role_librarian;
GRANT INSERT, UPDATE ON library.reservation  TO role_librarian;
GRANT INSERT         ON library.review       TO role_librarian;
GRANT EXECUTE ON PROCEDURE library.close_reader TO role_librarian;   -- закрытие билета с обезличиванием
-- (процедура выполняется с правами создателя, SQL SECURITY DEFINER, поэтому сама может записать closed_on)

-- Комплектование: каталог и экземпляры, читатели и выдачи недоступны.
-- Новая книга заводится процедурой add_book (прямой INSERT в book не выдан),
-- удалять авторов и жанры у книги нельзя (DELETE не выдан)
GRANT SELECT ON library.genre TO role_cataloger;
GRANT SELECT, UPDATE ON library.book TO role_cataloger;
GRANT SELECT, INSERT, UPDATE ON library.author      TO role_cataloger;
GRANT SELECT, INSERT, UPDATE ON library.publisher   TO role_cataloger;
GRANT SELECT, INSERT, UPDATE ON library.edition     TO role_cataloger;
GRANT SELECT, INSERT, UPDATE ON library.copy        TO role_cataloger;
GRANT SELECT, INSERT ON library.book_author TO role_cataloger;
GRANT SELECT, INSERT ON library.book_genre  TO role_cataloger;
GRANT EXECUTE ON PROCEDURE library.add_book TO role_cataloger;
GRANT SELECT ON library.v_book_stats    TO role_cataloger;
GRANT SELECT ON library.v_genre_stats   TO role_cataloger;
GRANT SELECT ON library.v_unused_copies TO role_cataloger;

-- Аналитик и BI-система: только представления без ФИО и контактов
GRANT SELECT ON library.report_period         TO role_analyst;
GRANT SELECT ON library.v_book_stats          TO role_analyst;
GRANT SELECT ON library.v_author_stats        TO role_analyst;
GRANT SELECT ON library.v_genre_stats         TO role_analyst;
GRANT SELECT ON library.v_loan_monthly        TO role_analyst;
GRANT SELECT ON library.v_unused_copies       TO role_analyst;
GRANT SELECT ON library.v_interest_conversion TO role_analyst;

-- Пользователи получают роли; роли включаются при входе
CREATE USER 'abonement'@'localhost' IDENTIFIED BY 'Abonement_2026!';
CREATE USER 'catalog'@'localhost'   IDENTIFIED BY 'Catalog_2026!';
CREATE USER 'datalens'@'%'          IDENTIFIED BY 'DataLens_2026!' REQUIRE SSL;   -- DataLens подключается только по SSL
GRANT role_librarian TO 'abonement'@'localhost';
GRANT role_cataloger TO 'catalog'@'localhost';
GRANT role_analyst   TO 'datalens'@'%';
SET DEFAULT ROLE ALL TO 'abonement'@'localhost', 'catalog'@'localhost', 'datalens'@'%';

SHOW GRANTS FOR 'datalens'@'%' USING role_analyst;
