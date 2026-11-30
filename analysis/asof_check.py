# -*- coding: utf-8 -*-
"""Проверка отчёта «на прошлую дату»: запросы 04_analytics.sql (в переводе на SQLite) считаются
(а) по полной базе с концом периода D и (б) по базе, урезанной до того, что было известно на дату D.
Если показатели привязаны к датам правильно, результаты совпадают."""
import sqlite3, shutil, math, sys

def connect(path):
    db = sqlite3.connect(path)
    db.create_function('ceil', 1, lambda x: None if x is None else math.ceil(x))
    return db

def truncate(src, dst, D):
    shutil.copy(src, dst)
    db = sqlite3.connect(dst)
    db.executescript(f"""
      DELETE FROM loan WHERE issue_date > '{D}';
      UPDATE loan SET return_date = NULL WHERE return_date > '{D}';
      UPDATE loan SET lost_on = NULL WHERE lost_on > '{D}';
      DELETE FROM reservation WHERE created_on > '{D}';
      UPDATE reservation SET status = 'active', closed_on = NULL WHERE closed_on > '{D}';
      DELETE FROM review WHERE reviewed_on > '{D}';
      DELETE FROM reader_genre WHERE noted_on > '{D}';
      DELETE FROM copy WHERE acquired_date > '{D}';
      UPDATE copy SET status = 'available', withdrawn_date = NULL, withdraw_reason = NULL WHERE withdrawn_date > '{D}';
    """)
    db.commit(); db.close()

def report(db, d1, d2, new=True):
    n = (sqlite3.connect(':memory:').execute(f"SELECT julianday('{d2}') - julianday('{d1}') + 1").fetchone()[0])
    ret = f"AND l.return_date <= '{d2}'" if new else ""
    out = {}
    dur = db.execute(f"""SELECT AVG(julianday(l.return_date) - julianday(l.issue_date)) FROM loan l
                        WHERE l.return_date IS NOT NULL {ret} AND l.issue_date BETWEEN '{d1}' AND '{d2}'""").fetchone()[0]
    out['avg_days'] = round(dur, 4)
    rv_filter = f"WHERE reviewed_on <= '{d2}'" if new else ""
    out['Q5_total'] = db.execute(f"SELECT COUNT(*), ROUND(AVG(score), 2) FROM review {rv_filter}").fetchone()
    rows = db.execute(f"""
    WITH fund AS (
      SELECT e.book_id, SUM(max(0, julianday(min(coalesce(c.withdrawn_date, date('{d2}', '+1 day')), date('{d2}', '+1 day')))
                                 - julianday(max(c.acquired_date, '{d1}')))) / {n} AS avg_copies
      FROM copy c JOIN edition e ON e.edition_id = c.edition_id GROUP BY e.book_id),
    lo AS (SELECT e.book_id, COUNT(*) loans, COUNT(DISTINCT l.reader_id) readers FROM loan l
           JOIN copy c ON c.copy_id = l.copy_id JOIN edition e ON e.edition_id = c.edition_id
           WHERE l.issue_date BETWEEN '{d1}' AND '{d2}' GROUP BY e.book_id),
    q AS (SELECT book_id, COUNT(*) queue FROM reservation
          WHERE created_on <= '{d2}' AND (closed_on IS NULL OR closed_on > '{d2}') GROUP BY book_id),
    rv AS (SELECT book_id, COUNT(*) n_scores, AVG(score) avg_score FROM review WHERE reviewed_on <= '{d2}' GROUP BY book_id),
    now_c AS (SELECT e.book_id, COUNT(*) copies_now FROM copy c JOIN edition e ON e.edition_id = c.edition_id
              WHERE c.acquired_date <= '{d2}' AND (c.withdrawn_date IS NULL OR c.withdrawn_date > '{d2}') GROUP BY e.book_id),
    b AS (SELECT bk.book_id, coalesce(lo.loans, 0) loans, coalesce(lo.readers, 0) readers, f.avg_copies,
                 coalesce(now_c.copies_now, 0) copies_now, coalesce(q.queue, 0) queue,
                 coalesce(rv.n_scores, 0) n_scores, rv.avg_score, f.avg_copies >= 0.25 AS in_rating
          FROM book bk JOIN fund f ON f.book_id = bk.book_id LEFT JOIN lo ON lo.book_id = bk.book_id
          LEFT JOIN q ON q.book_id = bk.book_id LEFT JOIN rv ON rv.book_id = bk.book_id
          LEFT JOIN now_c ON now_c.book_id = bk.book_id
          WHERE f.avg_copies > 0)
    SELECT book_id, loans, readers, round(avg_copies, 2), copies_now, queue, n_scores,
           CASE WHEN n_scores >= 5 THEN round(avg_score, 2) END,
           CASE WHEN in_rating THEN round(loans / avg_copies, 1) END AS turnover,
           CASE WHEN in_rating THEN RANK() OVER (PARTITION BY in_rating ORDER BY loans DESC) END,
           CASE WHEN in_rating THEN RANK() OVER (PARTITION BY in_rating ORDER BY loans / avg_copies DESC) END,
           max(0, ceil(queue * round({dur}, 1) / 30.0) - copies_now) AS extra_copies
    FROM b ORDER BY book_id""").fetchall()
    out['v_book_stats'] = rows
    out['Q6'] = sorted((r[0], r[-1]) for r in rows if r[-1] > 0 or (r[8] is not None and r[8] > (n / dur) * 0.75))
    ll = f"AND l2.issue_date <= '{d2}'" if new else ""
    out['v_unused'] = db.execute(f"""
      SELECT c.inventory_no, (SELECT MAX(l2.issue_date) FROM loan l2 WHERE l2.copy_id = c.copy_id {ll})
      FROM copy c WHERE c.acquired_date <= '{d1}' AND (c.withdrawn_date IS NULL OR c.withdrawn_date > '{d2}')
        AND NOT EXISTS (SELECT 1 FROM loan l WHERE l.copy_id = c.copy_id AND l.issue_date BETWEEN '{d1}' AND '{d2}')
      ORDER BY 1""").fetchall()
    ng = f"AND rg.noted_on <= '{d2}'" if new else ""
    out['Q8'] = db.execute(f"""
      WITH act AS (SELECT DISTINCT l.reader_id, bg.genre_id FROM loan l JOIN copy c ON c.copy_id = l.copy_id
                   JOIN edition e ON e.edition_id = c.edition_id JOIN book_genre bg ON bg.book_id = e.book_id
                   WHERE l.issue_date BETWEEN '{d1}' AND '{d2}'),
           ar AS (SELECT DISTINCT reader_id FROM loan WHERE issue_date BETWEEN '{d1}' AND '{d2}')
      SELECT rg.genre_id, COUNT(*), SUM(act.reader_id IS NOT NULL) FROM reader_genre rg
      JOIN ar ON ar.reader_id = rg.reader_id
      LEFT JOIN act ON act.reader_id = rg.reader_id AND act.genre_id = rg.genre_id
      WHERE 1 = 1 {ng} GROUP BY rg.genre_id ORDER BY 1""").fetchall()
    return out

if __name__ == '__main__':
    D1, D2 = '2024-11-01', '2025-10-31'
    truncate('out/truth.sqlite', '/tmp/asof.sqlite', D2)
    full, cut = connect('out/truth.sqlite'), connect('/tmp/asof.sqlite')
    for label, new in (('старые запросы', False), ('новые запросы', True)):
        a, b = report(full, D1, D2, new), report(cut, D1, D2, new)
        diff = [k for k in a if a[k] != b[k]]
        print(label, '-> расхождения:', diff or 'нет')
        if diff:
            for k in diff:
                if k in ('avg_days', 'Q5_total'): print('   ', k, a[k], 'vs', b[k])
                else:
                    da = set(a[k]) ^ set(b[k]); print('   ', k, 'строк с расхождением:', len(da))
    # сводка нового отчёта на 31.10.2025
    r = report(cut, D1, D2, True)
    rated = [x for x in r['v_book_stats'] if x[8] is not None]
    print('На 31.10.2025: средний срок', r['avg_days'], '| оценок и средний балл', r['Q5_total'],
          '| книг в рейтинге', len(rated), '| невостребованных', len(r['v_unused']),
          '| к закупке по очереди', sum(x[-1] for x in r['v_book_stats']))
    # текущий отчёт: числа не должны измениться
    cur = report(full, '2025-11-01', '2026-10-31', True)
    rated = [x for x in cur['v_book_stats'] if x[8] is not None]
    print('На 31.10.2026: средний срок', cur['avg_days'], '| оценок и средний балл', cur['Q5_total'],
          '| книг в рейтинге', len(rated), '| всего книг в представлении', len(cur['v_book_stats']),
          '| невостребованных', len(cur['v_unused']), '| к закупке по очереди', sum(x[-1] for x in cur['v_book_stats']),
          '| книги с очередью вне рейтинга', [x[0] for x in cur['v_book_stats'] if x[8] is None and x[5] > 0])
