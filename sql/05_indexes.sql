USE library;

EXPLAIN
SELECT COUNT(*), COUNT(DISTINCT reader_id)
FROM loan WHERE issue_date BETWEEN '2025-11-01' AND '2026-10-31';

EXPLAIN
SELECT reader_id FROM reservation
WHERE book_id = 168 AND status = 'active'
ORDER BY created_on, reservation_id LIMIT 1;

EXPLAIN
SELECT COUNT(*) FROM copy c
WHERE NOT EXISTS (SELECT 1 FROM loan l
                  WHERE l.copy_id = c.copy_id AND l.issue_date BETWEEN '2025-11-01' AND '2026-10-31');

EXPLAIN SELECT COUNT(*) FROM loan WHERE YEAR(issue_date) = 2026;
EXPLAIN SELECT COUNT(*) FROM loan WHERE issue_date BETWEEN '2026-01-01' AND '2026-12-31';

EXPLAIN SELECT * FROM v_genre_stats;

CREATE INDEX idx_loan_issue ON loan (issue_date, copy_id, reader_id);
CREATE INDEX idx_loan_copy_issue ON loan (copy_id, issue_date);
CREATE INDEX idx_res_book_status ON reservation (book_id, status, created_on);

ANALYZE TABLE loan, reservation;

EXPLAIN ANALYZE
SELECT COUNT(*), COUNT(DISTINCT reader_id)
FROM loan WHERE issue_date BETWEEN '2025-11-01' AND '2026-10-31';

SHOW INDEX FROM loan;
