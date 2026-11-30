# -*- coding: utf-8 -*-
"""Независимый пересчёт ключевых цифр главы 3 по выгрузкам представлений (папка datalens_csv).
Запуск из корня архива: python analysis/check_results.py   (нужен только Python 3; SciPy – по желанию)."""
import csv, math, statistics, os

D = os.path.join(os.path.dirname(__file__), '..', 'datalens_csv')
def rd(name):
    with open(os.path.join(D, name), encoding='utf-8') as f:
        return list(csv.DictReader(f, delimiter=';'))
num = lambda x: float(x) if x not in ('', None) else 0.0

# 1. Выдачи за период и изменение к прошлому году
M = rd('v_loan_monthly.csv')
cur = sum(num(r['loans']) for r in M if '2025-11-01' <= r['month_start'] <= '2026-10-01')
prev = sum(num(r['loans']) for r in M if '2024-11-01' <= r['month_start'] <= '2025-10-01')
print(f'Выдачи: {cur:.0f} (прошлый год {prev:.0f}), изменение {100 * (cur / prev - 1):+.1f} %')

# 2. Ранговая корреляция Спирмена между выдачами и обращаемостью
B = rd('v_book_stats.csv')
loans = [num(r['loans']) for r in B]
turn = [num(r['turnover']) for r in B]
def ranks(v):                                   # средние ранги для равных значений
    order = sorted(range(len(v)), key=lambda i: v[i])
    r = [0.0] * len(v); i = 0
    while i < len(v):
        j = i
        while j + 1 < len(v) and v[order[j + 1]] == v[order[i]]:
            j += 1
        for k in range(i, j + 1):
            r[order[k]] = (i + j) / 2 + 1
        i = j + 1
    return r
def pearson(x, y):
    mx, my = statistics.mean(x), statistics.mean(y)
    sxy = sum((a - mx) * (b - my) for a, b in zip(x, y))
    return sxy / math.sqrt(sum((a - mx) ** 2 for a in x) * sum((b - my) ** 2 for b in y))
rho = pearson(ranks(loans), ranks(turn))
try:
    from scipy import stats
    rho_scipy = stats.spearmanr(loans, turn).statistic
except ImportError:
    rho_scipy = None
print(f'Книг в рейтинге: {len(B)}; Спирмен rho = {rho:.2f}' + (f' (SciPy: {rho_scipy:.2f})' if rho_scipy is not None else ''))

# 3. Лидеры: места 1-10 с учётом равных мест
top_l = {r['title'] for r in B if num(r['rank_loans']) <= 10}
top_t = {r['title'] for r in B if num(r['rank_turnover']) <= 10}
print(f'Места 1-10: по выдачам {len(top_l)} книг, по обращаемости {len(top_t)}, общих {len(top_l & top_t)}: {sorted(top_l & top_t)}')

# 4. Очереди и размер фонда
q = [r for r in B if num(r['queue']) > 0]
nq = [r for r in B if num(r['queue']) == 0]
print(f'Книг с очередью {len(q)}, броней {sum(num(r["queue"]) for r in q):.0f}; '
      f'медиана экземпляров {statistics.median(num(r["avg_copies"]) for r in q):.1f} против '
      f'{statistics.median(num(r["avg_copies"]) for r in nq):.1f}; '
      f'не больше двух экземпляров: {100 * sum(num(r["copies_now"]) <= 2 for r in q) / len(q):.0f} % '
      f'против {100 * sum(num(r["copies_now"]) <= 2 for r in B) / len(B):.0f} % всех книг')

# 5. Невостребованные экземпляры
U = rd('v_unused_copies.csv')
print(f'Невостребованных экземпляров: {len(U)}')

# 6. Подтверждение интереса по жанрам
I = rd('v_interest_conversion.csv')
lo = min(I, key=lambda r: num(r['conversion_pct'])); hi = max(I, key=lambda r: num(r['conversion_pct']))
print(f'Подтверждение интереса: от {lo["conversion_pct"]} % ({lo["genre"]}) до {hi["conversion_pct"]} % ({hi["genre"]})')

# 7. Закупка по запросу Q6: формула (2) + по 1 экз. при обращаемости выше 3/4 предельной
limit = 365 / 15.0                              # средний срок у читателя 15,0 дня (запрос Q6)
deficit = [r for r in B if num(r['turnover']) >= limit / 2 or num(r['queue']) >= 2]
by_queue = sum(num(r['extra_copies']) for r in deficit)
by_turn = sum(1 for r in deficit if num(r['extra_copies']) == 0 and num(r['turnover']) > limit * 0.75)
print(f'Дефицитных книг {len(deficit)}; к закупке {by_queue:.0f} по формуле (2) + {by_turn} по обращаемости = {by_queue + by_turn:.0f}')
