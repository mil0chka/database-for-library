USE library;
START TRANSACTION;

SET @free_copy = (SELECT c.copy_id FROM copy c JOIN edition e ON e.edition_id = c.edition_id
                  WHERE c.status = 'available'
                    AND c.copy_id NOT IN (SELECT copy_id FROM loan WHERE return_date IS NULL AND lost_on IS NULL)
                    AND e.book_id NOT IN (SELECT book_id FROM reservation WHERE status = 'active')
                  ORDER BY c.copy_id LIMIT 1);
SET @gone_copy = (SELECT copy_id FROM copy WHERE status = 'withdrawn' ORDER BY copy_id LIMIT 1);
SET @reader = (SELECT reader_id FROM reader WHERE closed_on IS NULL ORDER BY reader_id LIMIT 1);
SET @closed = (SELECT reader_id FROM reader WHERE closed_on IS NOT NULL ORDER BY reader_id LIMIT 1);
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
SET @other   = (SELECT reader_id FROM reader WHERE closed_on IS NULL
                  AND reader_id NOT IN (SELECT reader_id FROM reservation WHERE book_id = @q_book AND status = 'active')
                ORDER BY reader_id LIMIT 1);

INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);
SET @new_loan = LAST_INSERT_ID();

INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);

INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (-1, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);

INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@gone_copy, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);

UPDATE loan SET return_date = CURDATE() WHERE loan_id = @new_loan;
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @closed, CURDATE(), CURDATE() + INTERVAL 14 DAY);

INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
SELECT @free_copy, @reader, acquired_date - INTERVAL 1 DAY, acquired_date + INTERVAL 13 DAY
FROM copy WHERE copy_id = @free_copy;

SET @late_reader = (SELECT r.reader_id FROM reader r, copy c
                    WHERE c.copy_id = @free_copy AND r.closed_on IS NULL
                      AND r.registered_on > c.acquired_date + INTERVAL 1 DAY
                    ORDER BY r.reader_id LIMIT 1);
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
SELECT @free_copy, @late_reader, registered_on - INTERVAL 1 DAY, registered_on + INTERVAL 13 DAY
FROM reader WHERE reader_id = @late_reader;

UPDATE loan SET return_date = issue_date - INTERVAL 1 DAY WHERE loan_id = @new_loan;

UPDATE loan SET reader_id = @closed WHERE loan_id = @new_loan;

UPDATE loan SET return_date = NULL WHERE loan_id = @new_loan;

INSERT INTO reservation (reader_id, book_id, created_on)
SELECT @reader, e.book_id, CURDATE() FROM copy c JOIN edition e ON e.edition_id = c.edition_id
WHERE c.copy_id = @free_copy;

INSERT INTO reservation (reader_id, book_id, created_on)
VALUES (@closed, @q_book, CURDATE());

INSERT INTO reservation (reader_id, book_id, created_on) VALUES (@q_first, @q_book, CURDATE());

UPDATE loan SET return_date = CURDATE() WHERE loan_id = @q_loan;
INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@q_copy, @other, CURDATE(), CURDATE() + INTERVAL 14 DAY);

INSERT INTO reservation (reader_id, book_id, created_on) VALUES (@other, @q_book, CURDATE());

INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@q_copy, @q_first, CURDATE(), CURDATE() + INTERVAL 14 DAY);
SELECT reservation_id, status, closed_on FROM reservation
WHERE book_id = @q_book AND reader_id = @q_first ORDER BY reservation_id DESC LIMIT 1;

INSERT INTO review (reader_id, book_id, score, reviewed_on) VALUES (@reader, 1, 6, CURDATE());

INSERT INTO book_genre (book_id, genre_id, is_primary)
SELECT 1, genre_id, 1 FROM genre
WHERE genre_id NOT IN (SELECT genre_id FROM book_genre WHERE book_id = 1) ORDER BY genre_id LIMIT 1;

DELETE FROM reader WHERE reader_id = @reader;

INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @reader, CURDATE(), CURDATE() + INTERVAL 14 DAY);
SET @lost_loan = LAST_INSERT_ID();
UPDATE loan SET lost_on = CURDATE() WHERE loan_id = @lost_loan;
SELECT copy_id, status, withdrawn_date, withdraw_reason FROM copy WHERE copy_id = @free_copy;

INSERT INTO loan (copy_id, reader_id, issue_date, due_date)
VALUES (@free_copy, @other, CURDATE(), CURDATE() + INTERVAL 14 DAY);

ROLLBACK;

SET @busy = (SELECT l.reader_id FROM loan l JOIN reader r ON r.reader_id = l.reader_id
             WHERE l.return_date IS NULL AND l.lost_on IS NULL AND r.closed_on IS NULL
             ORDER BY l.reader_id LIMIT 1);
CALL close_reader(@busy, CURDATE());

CALL add_book('Проверочная книга', 2026, 99999, 1, @b);

CALL add_book('Проверочная книга', 2026, 1, 1, @b);
SELECT b.book_id, b.title, ba.author_id, bg.genre_id, bg.is_primary
FROM book b JOIN book_author ba ON ba.book_id = b.book_id JOIN book_genre bg ON bg.book_id = b.book_id
WHERE b.book_id = @b;

INSERT INTO reader (card_number, last_name, first_name, email, category_id, registered_on)
VALUES ('Ч-999999', 'Проверкин', 'Тест', 'test@example.ru', 1, CURDATE());
SET @tr = LAST_INSERT_ID();
CALL close_reader(@tr, NULL);
SELECT last_name, closed_on FROM reader WHERE reader_id = @tr;
CALL close_reader(@tr, CURDATE());
SELECT reader_id, card_number, last_name, email, closed_on FROM reader WHERE reader_id = @tr;

DELETE FROM book_genre  WHERE book_id = @b;
DELETE FROM book_author WHERE book_id = @b;
DELETE FROM book        WHERE book_id = @b;
DELETE FROM reader      WHERE reader_id = @tr;
