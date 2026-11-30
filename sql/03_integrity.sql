-- =====================================================================
-- 03_integrity.sql  Триггеры и процедуры: правила, которые не выразить через CHECK
-- Создаются после загрузки истории: исторические выдачи уже проверены при очистке,
-- а триггеры контролируют новые операции абонемента.
-- =====================================================================
USE library;
DROP TRIGGER IF EXISTS trg_loan_bi;
DROP TRIGGER IF EXISTS trg_loan_ai;
DROP TRIGGER IF EXISTS trg_loan_bu;
DROP TRIGGER IF EXISTS trg_loan_au;
DROP TRIGGER IF EXISTS trg_res_bi;
DROP PROCEDURE IF EXISTS add_book;
DROP PROCEDURE IF EXISTS close_reader;

DELIMITER //

-- 1. Перед выдачей: экземпляр существует, не на руках и в фонде, билет
--    не закрыт, дата выдачи не раньше поступления экземпляра и записи
--    читателя. Свободные экземпляры книги в первую очередь отдаются
--    читателям из очереди: если свободных экземпляров не больше, чем
--    читателей впереди, выдача остальным запрещена
CREATE TRIGGER trg_loan_bi BEFORE INSERT ON loan FOR EACH ROW
BEGIN
  DECLARE v_book INT;
  DECLARE v_free INT;
  DECLARE v_ahead INT;
  DECLARE v_my_date DATE;
  DECLARE v_my_id INT;

  -- иначе для несуществующего экземпляра сработала бы проверка очереди
  IF NOT EXISTS (SELECT 1 FROM copy WHERE copy_id = NEW.copy_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Экземпляр не найден';
  END IF;
  IF EXISTS (SELECT 1 FROM loan WHERE copy_id = NEW.copy_id AND return_date IS NULL AND lost_on IS NULL) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Экземпляр уже выдан';   -- индекс uq_loan_open_copy страхует
  END IF;
  IF (SELECT status FROM copy WHERE copy_id = NEW.copy_id) <> 'available' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Экземпляр списан или находится в ремонте';
  END IF;
  IF (SELECT closed_on FROM reader WHERE reader_id = NEW.reader_id) IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Читательский билет закрыт';
  END IF;
  IF NEW.issue_date < (SELECT acquired_date FROM copy WHERE copy_id = NEW.copy_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Дата выдачи раньше поступления экземпляра';
  END IF;
  IF NEW.issue_date < (SELECT registered_on FROM reader WHERE reader_id = NEW.reader_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Дата выдачи раньше записи читателя';
  END IF;

  -- книга, к которой относится экземпляр
  SELECT e.book_id INTO v_book
  FROM copy c JOIN edition e ON e.edition_id = c.edition_id
  WHERE c.copy_id = NEW.copy_id;

  -- свободные экземпляры книги (выдаваемый экземпляр ещё свободен и тоже считается)
  SELECT COUNT(*) INTO v_free
  FROM copy c JOIN edition e ON e.edition_id = c.edition_id
  WHERE e.book_id = v_book AND c.status = 'available'
    AND c.copy_id NOT IN (SELECT copy_id FROM loan WHERE return_date IS NULL AND lost_on IS NULL);

  -- бронь самого читателя, если он стоит в очереди (NULL, если брони нет)
  SET v_my_id = (SELECT reservation_id FROM reservation
                 WHERE book_id = v_book AND reader_id = NEW.reader_id
                   AND status = 'active');
  SET v_my_date = (SELECT created_on FROM reservation
                   WHERE reservation_id = v_my_id);

  -- сколько читателей впереди: вся очередь, если своей брони нет, иначе те, кто встал раньше
  SELECT COUNT(*) INTO v_ahead
  FROM reservation
  WHERE book_id = v_book AND status = 'active'
    AND (v_my_id IS NULL OR (created_on, reservation_id) < (v_my_date, v_my_id));

  IF v_ahead >= v_free THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Свободные экземпляры отложены для читателей из очереди';
  END IF;
END//

-- 2. После выдачи бронь этого читателя на эту книгу считается выполненной
CREATE TRIGGER trg_loan_ai AFTER INSERT ON loan FOR EACH ROW
BEGIN
  -- при выдаче задним числом бронь закрывается не раньше своего создания
  UPDATE reservation
  SET status = 'fulfilled', closed_on = GREATEST(NEW.issue_date, created_on)
  WHERE reader_id = NEW.reader_id AND status = 'active'
    AND book_id = (SELECT e.book_id FROM copy c JOIN edition e ON e.edition_id = c.edition_id
                   WHERE c.copy_id = NEW.copy_id);
END//

-- 3. В оформленной выдаче нельзя подменить экземпляр, читателя и дату выдачи,
--    а закрытую выдачу (возврат или утрату) – снова открыть: экземпляр
--    опять числился бы на руках, а после утраты он уже списан (trg_loan_au)
CREATE TRIGGER trg_loan_bu BEFORE UPDATE ON loan FOR EACH ROW
BEGIN
  IF NEW.copy_id <> OLD.copy_id OR NEW.reader_id <> OLD.reader_id OR NEW.issue_date <> OLD.issue_date THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Нельзя менять экземпляр, читателя и дату выдачи';
  END IF;
  IF (OLD.return_date IS NOT NULL AND NEW.return_date IS NULL)
     OR (OLD.lost_on IS NOT NULL AND NEW.lost_on IS NULL) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Закрытую выдачу нельзя открыть';
  END IF;
END//

-- 3а. Регистрация утраты: экземпляр сразу списывается с причиной «утеря»,
--     поэтому повторно выдать его нельзя (trg_loan_bi проверяет статус)
CREATE TRIGGER trg_loan_au AFTER UPDATE ON loan FOR EACH ROW
BEGIN
  IF NEW.lost_on IS NOT NULL AND OLD.lost_on IS NULL THEN
    UPDATE copy
    SET status = 'withdrawn', withdrawn_date = NEW.lost_on, withdraw_reason = 'lost'
    WHERE copy_id = NEW.copy_id;
  END IF;
END//

-- 4. Бронь возможна только по открытому билету и только если свободных
--    экземпляров не больше, чем читателей в очереди (иначе книгу можно
--    сразу выдать)
CREATE TRIGGER trg_res_bi BEFORE INSERT ON reservation FOR EACH ROW
BEGIN
  IF (SELECT closed_on FROM reader
      WHERE reader_id = NEW.reader_id) IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Читательский билет закрыт';
  END IF;
  IF (SELECT COUNT(*)
      FROM copy c JOIN edition e ON e.edition_id = c.edition_id
      WHERE e.book_id = NEW.book_id AND c.status = 'available'
        AND c.copy_id NOT IN (SELECT copy_id FROM loan WHERE return_date IS NULL AND lost_on IS NULL))
     > (SELECT COUNT(*) FROM reservation WHERE book_id = NEW.book_id AND status = 'active') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Есть свободный экземпляр, бронь не нужна';
  END IF;
END//

-- 5. Новая книга заводится сразу с автором и основным жанром.
--    Три вставки идут в одной транзакции: если одна из них не пройдёт, откатываются все
--    (вызывать вне открытой транзакции: START TRANSACTION завершает текущую)
CREATE PROCEDURE add_book(IN p_title VARCHAR(255), IN p_year SMALLINT,
                          IN p_author_id INT, IN p_genre_id INT, OUT p_book_id INT)
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;     -- отменить уже сделанные вставки
    RESIGNAL;     -- и передать ошибку вызывающему
  END;

  IF NOT EXISTS (SELECT 1 FROM author WHERE author_id = p_author_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Автор не найден';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM genre WHERE genre_id = p_genre_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Жанр не найден';
  END IF;

  START TRANSACTION;
  INSERT INTO book (title, first_pub_year) VALUES (p_title, p_year);
  SET p_book_id = LAST_INSERT_ID();
  INSERT INTO book_author (book_id, author_id, author_position) VALUES (p_book_id, p_author_id, 1);
  INSERT INTO book_genre (book_id, genre_id, is_primary) VALUES (p_book_id, p_genre_id, 1);
  COMMIT;
END//

-- 6. Закрытие читательского билета с обезличиванием (152-ФЗ): ФИО, номер билета, дата рождения
--    и контакты заменяются служебными значениями, анкета удаляется, reader_id и история выдач
--    сохраняются. Закрыть билет, пока у читателя есть книги, нельзя
CREATE PROCEDURE close_reader(IN p_reader_id INT, IN p_date DATE)
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  IF NOT EXISTS (SELECT 1 FROM reader WHERE reader_id = p_reader_id AND closed_on IS NULL) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Читатель не найден или билет уже закрыт';
  END IF;
  IF p_date IS NULL OR p_date > CURDATE()
     OR p_date < (SELECT registered_on FROM reader WHERE reader_id = p_reader_id) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Неверная дата закрытия билета';
  END IF;
  IF EXISTS (SELECT 1 FROM loan WHERE reader_id = p_reader_id AND return_date IS NULL AND lost_on IS NULL) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'У читателя есть книги на руках';
  END IF;

  START TRANSACTION;
  -- при закрытии задним числом бронь закрывается не раньше своего создания
  UPDATE reservation
  SET status = 'cancelled', closed_on = GREATEST(p_date, created_on)
  WHERE reader_id = p_reader_id AND status = 'active';
  DELETE FROM reader_genre WHERE reader_id = p_reader_id;
  UPDATE reader
  SET closed_on = p_date, card_number = CONCAT('X-', reader_id), last_name = 'Удалён', first_name = 'Удалён',
      patronymic = NULL, birth_date = NULL, email = NULL, phone = NULL
  WHERE reader_id = p_reader_id;
  COMMIT;
END//

DELIMITER ;
