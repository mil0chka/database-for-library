-- =====================================================================
-- 05_indexes.sql  Оптимизация: планы запросов до и после создания индексов
-- Запускать после 04_analytics.sql. Сначала выполните блок «ДО», затем
-- создайте индексы и выполните тот же блок ещё раз.
-- Скрипт рассчитан на один запуск: повторный CREATE INDEX даёт ошибку 1061
-- (в MySQL нет CREATE INDEX IF NOT EXISTS), поэтому перед повтором базу
-- пересоздают скриптами 01–04.
-- =====================================================================
USE library;

-- ---------- ДО: контрольные запросы ----------
-- E1. Выдачи за период анализа (основа запросов Q1-Q3, Q8)
EXPLAIN
SELECT COUNT(*), COUNT(DISTINCT reader_id)
FROM loan WHERE issue_date BETWEEN '2025-11-01' AND '2026-10-31';

-- E2. Активные брони книги в порядке очереди (их считают триггеры trg_loan_bi и trg_res_bi;
--     168 – «Атомные привычки»)
EXPLAIN
SELECT reader_id FROM reservation
WHERE book_id = 168 AND status = 'active'
ORDER BY created_on, reservation_id LIMIT 1;

-- E3. Проверка «были ли выдачи экземпляра в периоде» (запрос Q7)
EXPLAIN
SELECT COUNT(*) FROM copy c
WHERE NOT EXISTS (SELECT 1 FROM loan l
                  WHERE l.copy_id = c.copy_id AND l.issue_date BETWEEN '2025-11-01' AND '2026-10-31');

-- E4. Условие с функцией над столбцом: индекс по дате не может использоваться для диапазона
EXPLAIN SELECT COUNT(*) FROM loan WHERE YEAR(issue_date) = 2026;
-- то же условие в виде диапазона
EXPLAIN SELECT COUNT(*) FROM loan WHERE issue_date BETWEEN '2026-01-01' AND '2026-12-31';

-- E5. План реального представления (Q3): в строке таблицы l (loan) смотрите столбцы type и key.
--     Границы периода берутся из report_period, поэтому план может отличаться от E1
EXPLAIN SELECT * FROM v_genre_stats;

-- ---------- Индексы ----------
-- покрывающий индекс по дате выдачи: диапазон дат читается прямо из индекса
CREATE INDEX idx_loan_issue ON loan (issue_date, copy_id, reader_id);
-- составной индекс «экземпляр + дата»; заменяет автоматический индекс внешнего ключа по copy_id
CREATE INDEX idx_loan_copy_issue ON loan (copy_id, issue_date);
-- «книга + статус + дата брони»: триггеры сразу находят активные брони книги в порядке очереди;
-- заменяет автоматический индекс внешнего ключа по book_id.
-- Аналитические запросы считают очередь на дату по created_on/closed_on и этот индекс не используют
CREATE INDEX idx_res_book_status ON reservation (book_id, status, created_on);

ANALYZE TABLE loan, reservation;

-- ---------- ПОСЛЕ: повторить блок «ДО» и сравнить столбцы type, key, rows, Extra ----------
-- Для замера фактического времени:
EXPLAIN ANALYZE
SELECT COUNT(*), COUNT(DISTINCT reader_id)
FROM loan WHERE issue_date BETWEEN '2025-11-01' AND '2026-10-31';

SHOW INDEX FROM loan;
