-- =====================================================================
-- 07_tests.sql  Проверка ограничений целостности и прав доступа
-- Все проверки выполняются внутри транзакции и откатываются в конце.
-- Запуск из консоли: mysql --force ... < 07_tests.sql
-- (в MySQL Workbench включите Query -> Continue on SQL Error).
-- Ожидаемый результат каждой проверки указан в комментарии.
-- =====================================================================
USE library;
START TRANSACTION;

-- ---------- исходные данные для проверок ----------
-- свободный экземпляр книги без очереди
SET @free_copy = (SELECT c.copy_id FROM copy c JOIN edition e ON e.edition_id = c.edition_id
                  WHERE c.status = 'available'
                    AND c.copy_id NOT IN (SELECT copy_id FROM loan WHERE return_date IS NULL AND lost_on IS NULL)
                    AND e.book_id NOT IN (SELECT book_id FROM reservation WHERE status = 'active')
                  ORDER BY c.copy_id LIMIT 1);
SET @gone_copy = (SELECT copy_id FROM copy WHERE status = 'withdrawn' ORDER BY copy_id LIMIT 1);
-- читатель с открытым билетом и закрытый билет
SET @reader = (SELECT reader_id FROM reader WHERE closed_on IS NULL ORDER BY reader_id LIMIT 1);
SET @closed = (SELECT reader_id FROM reader WHERE closed_on IS NOT NULL ORDER BY reader_id LIMIT 1);
-- выдача книги с очередью, у которой нет свободных экземпляров: иначе
-- T8 и T9 дали бы не те результаты, которых ждут
SET @q_loan = (SELECT l.loan_id FROM loan l JOIN copy c ON c.copy_id = l.copy_id
               JOIN edition e ON e.edition_id = c.edition_id
               WHERE l.return_date IS NULL AND l.lost_on IS NULL
                 AND e.book_id IN (SELECT book_id FROM reservation WHERE status = 'active')
                 AND NOT EXISTS (SELECT 1 FROM copy c2
                     JOIN edition e2 ON e2.edition_id = c2.edition_id
                     WHERE e2.book_id = e.book_id AND c2.status = 'available'
                       AND c2.copy_id NOT IN (SELECT copy_id FROM loan
                           WHERE return_date IS NULL AND lost_on IS NULL))
               ORDER BY l.loan_id LIMIT 1);
SET @q_copy  = (SELECT copy_id FROM loan WHERE loan_id = @q_loan);
SET @q_book  = (SELECT e.book_id FROM copy c JOIN edition e ON e.edition_id = c.edition_id WHERE c.copy_id = @q_copy);
SET @q_first = (SELECT reader_id FROM reservation WHERE book_id = @q_book AND status = 'active'
                ORDER BY created_on, reservation_id LIMIT 1);
-- читатель, который ещё не стоит в очереди на эту книгу
SET @other   = (SELECT reader_id FROM reader WHERE closed_on IS NULL
                  AND reader_id NOT IN (SELECT reader_id FROM reservation WHERE book_id = @q_book AND status = 'active')
                ORDER BY reader_id LIMIT 1);

-- T1 (успех) выдача свободного экземпляра
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);
SET @new_loan = LAST_INSERT_ID();

-- T2 повторная выдача экземпляра, который уже на руках -> ошибка 1644 «Экземпляр уже выдан»
--    (если триггер отключить, ту же выдачу остановит индекс uq_loan_open_copy с ошибкой 1062)
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);

-- T2a выдача несуществующего экземпляра -> ошибка 1644 «Экземпляр не найден»
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (-1, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);

-- T3 выдача списанного экземпляра -> ошибка 1644 «Экземпляр списан или находится в ремонте»
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@gone_copy, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);

-- T4 выдача по закрытому билету -> ошибка 1644 «Читательский билет закрыт»
UPDATE loan SET return_date = CURDATE() WHERE loan_id = @new_loan;
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @closed, CURDATE(), CURDATE() + INTERVAL 14 DAY);

-- T4a выдача с датой раньше поступления экземпляра -> ошибка 1644 «Дата выдачи раньше поступления экземпляра»
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
SELECT @free_copy, @reader, acquired_date - INTERVAL 1 DAY, acquired_date + INTERVAL 13 DAY
FROM copy WHERE copy_id = @free_copy;

-- T4b выдача с датой раньше записи читателя -> ошибка 1644 «Дата выдачи раньше записи читателя»
--     (берётся читатель, записавшийся позже поступления экземпляра, чтобы сработала именно эта проверка)
SET @late_reader = (SELECT r.reader_id FROM reader r, copy c
                    WHERE c.copy_id = @free_copy AND r.closed_on IS NULL
                      AND r.registered_on > c.acquired_date + INTERVAL 1 DAY
                    ORDER BY r.reader_id LIMIT 1);
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
SELECT @free_copy, @late_reader, registered_on - INTERVAL 1 DAY, registered_on + INTERVAL 13 DAY
FROM reader WHERE reader_id = @late_reader;

-- T5 дата возврата раньше даты выдачи -> ошибка 3819 (chk_loan_return)
UPDATE loan SET return_date = issue_date - INTERVAL 1 DAY WHERE loan_id = @new_loan;

-- T6 подмена читателя в выдаче -> ошибка 1644 «Нельзя менять экземпляр, читателя и дату выдачи»
UPDATE loan SET reader_id = @closed WHERE loan_id = @new_loan;

-- T6a снятие отметки о возврате -> ошибка 1644 «Закрытую выдачу нельзя открыть»
UPDATE loan SET return_date = NULL WHERE loan_id = @new_loan;

-- T7 бронь книги, у которой есть свободный экземпляр -> ошибка 1644 «Есть свободный экземпляр…»
INSERT INTO reservation (reader_id, book_id, created_on)
SELECT @reader, e.book_id, CURDATE() FROM copy c JOIN edition e ON e.edition_id = c.edition_id
WHERE c.copy_id = @free_copy;

-- T7a бронь по закрытому билету -> ошибка 1644 «Читательский билет закрыт»
INSERT INTO reservation (reader_id, book_id, created_on)
VALUES (@closed, @q_book, CURDATE());

-- T8 вторая активная бронь того же читателя на ту же книгу -> ошибка 1062 (uq_res_active)
INSERT INTO reservation (reader_id, book_id, created_on) VALUES (@q_first, @q_book, CURDATE());

-- T9 книгу из очереди вернули и пытаются выдать читателю не из очереди, хотя свободный
--    экземпляр один, а очередь не пуста -> ошибка 1644 «Свободные экземпляры отложены для читателей из очереди»
UPDATE loan SET return_date = CURDATE() WHERE loan_id = @q_loan;
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@q_copy, @other, CURDATE(), CURDATE() + INTERVAL 14 DAY);

-- T9a (успех) экземпляр на полке отложен для первого в очереди, но встать в очередь можно
INSERT INTO reservation (reader_id, book_id, created_on) VALUES (@other, @q_book, CURDATE());

-- T10 (успех) выдача первому в очереди: его бронь становится fulfilled (trg_loan_ai)
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@q_copy, @q_first, CURDATE(), CURDATE() + INTERVAL 14 DAY);
SELECT reservation_id, status, closed_on FROM reservation
WHERE book_id = @q_book AND reader_id = @q_first ORDER BY reservation_id DESC LIMIT 1;

-- T11 оценка вне шкалы -> ошибка 3819 (chk_review_score)
INSERT INTO review (reader_id, book_id, score, reviewed_on) VALUES (@reader, 1, 6, CURDATE());

-- T12 второй основной жанр у книги -> ошибка 1062 (uq_book_primary_genre)
INSERT INTO book_genre (book_id, genre_id, is_primary)
SELECT 1, genre_id, 1 FROM genre
WHERE genre_id NOT IN (SELECT genre_id FROM book_genre WHERE book_id = 1) ORDER BY genre_id LIMIT 1;

-- T13 удаление читателя, у которого есть выдачи -> ошибка 1451 (внешний ключ)
DELETE FROM reader WHERE reader_id = @reader;

-- T13a (успех) утрата книги: выдача закрывается, экземпляр списывается (trg_loan_au)
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);
SET @lost_loan = LAST_INSERT_ID();
UPDATE loan SET lost_on = CURDATE() WHERE loan_id = @lost_loan;
SELECT copy_id, status, withdrawn_date, withdraw_reason FROM copy WHERE copy_id = @free_copy;

-- T13b повторная выдача утраченного экземпляра -> ошибка 1644 «Экземпляр списан или находится в ремонте»
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @other, CURDATE(), CURDATE() + INTERVAL 14 DAY);

ROLLBACK;

-- ---------- процедуры с собственной транзакцией (вызываются вне общей транзакции) ----------
-- Внутри общей транзакции их вызывать нельзя: START TRANSACTION в процедуре неявно
-- зафиксировал бы все предыдущие проверки.
-- T14 закрыть билет читателя, у которого есть книги на руках -> ошибка 1644 «У читателя есть книги на руках»
SET @busy = (SELECT l.reader_id FROM loan l JOIN reader r ON r.reader_id = l.reader_id
             WHERE l.return_date IS NULL AND l.lost_on IS NULL AND r.closed_on IS NULL
             ORDER BY l.reader_id LIMIT 1);
CALL close_reader(@busy, CURDATE());

-- T15 новая книга с несуществующим автором -> ошибка 1644 «Автор не найден», ничего не добавлено
CALL add_book('Проверочная книга', 2026, 99999, 1, @b);

-- T16 (успех) новая книга сразу с автором и основным жанром
CALL add_book('Проверочная книга', 2026, 1, 1, @b);
SELECT b.book_id, b.title, ba.author_id, bg.genre_id, bg.is_primary
FROM book b JOIN book_author ba ON ba.book_id = b.book_id JOIN book_genre bg ON bg.book_id = b.book_id
WHERE b.book_id = @b;

-- T17 закрытие билета проверочного читателя
INSERT INTO reader (card_number, last_name, first_name, email, category_id, registered_on)
VALUES ('Ч-999999', 'Проверкин', 'Тест', 'test@example.ru', 1, CURDATE());
SET @tr = LAST_INSERT_ID();
-- T17a закрытие без даты -> ошибка 1644 «Неверная дата закрытия билета», данные читателя не изменены
CALL close_reader(@tr, NULL);
SELECT last_name, closed_on FROM reader WHERE reader_id = @tr;
-- T17b (успех) закрытие с датой: проверочный читатель обезличивается
CALL close_reader(@tr, CURDATE());
SELECT reader_id, card_number, last_name, email, closed_on FROM reader WHERE reader_id = @tr;

-- уборка проверочных записей
DELETE FROM book_genre  WHERE book_id = @b;
DELETE FROM book_author WHERE book_id = @b;
DELETE FROM book        WHERE book_id = @b;
DELETE FROM reader      WHERE reader_id = @tr;

-- Проверка прав (выполнять, подключившись под соответствующим пользователем):
-- под 'abonement':  DELETE FROM library.loan WHERE loan_id = 1;                     -> ошибка 1142
-- под 'abonement':  UPDATE library.reader SET closed_on = CURDATE() WHERE reader_id = 1;  -> ошибка 1143
--                   (закрыть билет можно только процедурой close_reader, которая обезличивает данные)
-- под 'catalog':    SELECT * FROM library.reader;                                   -> ошибка 1142
-- под 'catalog':    INSERT INTO library.book (title) VALUES ('Без автора');         -> ошибка 1142
-- под 'datalens':   SELECT * FROM library.reader;                                   -> ошибка 1142
-- под 'datalens':   SELECT * FROM library.v_book_stats LIMIT 5;                     -> успех
