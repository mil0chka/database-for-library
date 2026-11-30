# -*- coding: utf-8 -*-
"""Генератор тестовых данных библиотеки (фиксированный seed -> воспроизводимый результат).
Пишет «чистую» эталонную базу truth.sqlite и «выгрузку старой системы» в CSV с типичными ошибками."""
import random, math, sqlite3, os, datetime as dt
from collections import defaultdict, deque
import catalog_src as C

R = random.Random(20261031)
D = dt.date
WARM = D(2024, 9, 1)          # прогрев модели (эти выдачи не выгружаются)
START = D(2024, 11, 1)        # начало электронной истории выдач
SNAP = D(2026, 10, 31)        # дата среза
OUT = 'out'
os.makedirs(OUT, exist_ok=True)

def daterange(a, b):
    d = a
    while d <= b:
        yield d
        d += dt.timedelta(days=1)

def is_open(d):               # абонемент закрыт по понедельникам и 1-8 января
    return d.weekday() != 0 and not (d.month == 1 and d.day <= 8)

def next_open(d):
    while not is_open(d):
        d += dt.timedelta(days=1)
    return d

def rand_date(a, b):
    return a + dt.timedelta(days=R.randint(0, (b - a).days))

# ---------- справочники ----------
genres = {i + 1: g for i, g in enumerate(C.GENRES)}
author_ids = {}
authors = []
for k, (ln, fn, pn, by, ctry) in C.AUTHORS.items():
    author_ids[k] = len(authors) + 1
    authors.append(dict(author_id=len(authors) + 1, last_name=ln, first_name=fn, patronymic=pn,
                        birth_year=by, country=ctry, key=k))
publishers = [dict(publisher_id=i + 1, name=n, city=c) for i, (n, c) in enumerate(C.PUBLISHERS)]
PUB_MODERN = {  # издательства по основному жанру
    1: [1, 2, 3], 2: [1, 2, 3], 3: [1, 2, 3], 4: [2, 1, 3], 5: [1, 2, 3], 6: [1, 4, 3],
    7: [3, 2, 1], 8: [4, 6, 7], 9: [5, 1, 8], 10: [1, 5, 2], 11: [8, 5, 2], 12: [2, 1, 3]}

def isbn13(body12):
    s = sum(int(c) * (1 if i % 2 == 0 else 3) for i, c in enumerate(body12))
    return body12 + str((10 - s % 10) % 10)

used_isbn = set()
def new_isbn():
    while True:
        b = '9785' + ''.join(str(R.randint(0, 9)) for _ in range(8))
        x = isbn13(b)
        if x not in used_isbn:
            used_isbn.add(x)
            return x

books, book_author, book_genre, editions, copies = [], [], [], [], []
quality = {}
inv = 104000
for bi, (title, auths, fy, gl, hot, ncop, mark) in enumerate(C.BOOKS, start=1):
    books.append(dict(book_id=bi, title=title, first_pub_year=fy, hot=hot, mark=mark))
    quality[bi] = min(4.8, max(2.8, 3.3 + 0.13 * hot + R.gauss(0, 0.3)))
    for pos, a in enumerate(auths, start=1):
        book_author.append(dict(book_id=bi, author_id=author_ids[a], author_position=pos))
    for j, g in enumerate(gl):
        book_genre.append(dict(book_id=bi, genre_id=g, is_primary=1 if j == 0 else 0))
    # издания
    plan = []
    if mark.startswith('new:'):
        acq = D.fromisoformat(mark[4:])
        plan.append(dict(pub_year=R.choice([2024, 2025]), soviet=False, n=ncop, acq=(acq, acq)))
    else:
        rest = ncop
        if fy and fy < 1985 and ncop >= 4:
            k = R.choice([1, 2])
            plan.append(dict(pub_year=R.randint(max(fy, 1972), 1989), soviet=True, n=k, acq=None))
            rest -= k
        if rest >= 3 and R.random() < 0.6:
            k = rest // 2
            plan.append(dict(pub_year=None, soviet=False, n=k, acq=None)); rest -= k
        plan.append(dict(pub_year=None, soviet=False, n=rest, acq=None))
    for p in plan:
        if p['pub_year'] is None:
            lo = max(2006, (fy or 2006))
            p['pub_year'] = R.randint(2014, 2021) if mark == 'school' else R.randint(min(lo, 2023), 2023)
        if p['soviet']:
            pubid = R.choice([9, 10]) if gl[0] != 8 else 7
            isbn = None
        else:
            pubid = R.choice(PUB_MODERN[gl[0]])
            isbn = new_isbn()
        eid = len(editions) + 1
        editions.append(dict(edition_id=eid, book_id=bi, publisher_id=pubid, isbn=isbn,
                             pub_year=p['pub_year'], pages=R.randint(180, 720)))
        for _ in range(p['n']):
            inv += R.randint(1, 9)
            if p['acq']:
                acq = p['acq'][0]
            elif p['soviet']:
                acq = rand_date(D(p['pub_year'], 3, 1), D(1991, 12, 20))
            elif mark == 'school':
                acq = rand_date(D(max(p['pub_year'], 2018), 6, 1), D(2022, 9, 30))
            else:
                acq = rand_date(D(p['pub_year'], 6, 1), D(2024, 9, 30))
            price = None if p['soviet'] else round(R.uniform(320, 1150), -1)
            copies.append(dict(copy_id=len(copies) + 1, edition_id=eid, book_id=bi,
                               inventory_no=str(inv), acquired_date=acq, price=price,
                               status='available', withdrawn_date=None, withdraw_reason=None))

# докупка во время периода (несколько популярных книг)
for title, d in [('Мастер и Маргарита', D(2026, 3, 12)), ('Дюна', D(2025, 12, 2)),
                 ('Вторая жизнь Уве', D(2026, 4, 21))]:
    b = next(x for x in books if x['title'] == title)
    e = [x for x in editions if x['book_id'] == b['book_id'] and x['isbn']][-1]
    inv += R.randint(1, 9)
    copies.append(dict(copy_id=len(copies) + 1, edition_id=e['edition_id'], book_id=b['book_id'],
                       inventory_no=str(inv), acquired_date=d, price=round(R.uniform(500, 900), -1),
                       status='available', withdrawn_date=None, withdraw_reason=None))

# списание ветхих экземпляров в течение периода (старые советские издания)
old = [c for c in copies if c['acquired_date'] < D(1992, 1, 1)]
R.shuffle(old)
planned_withdraw = {c['copy_id']: rand_date(D(2025, 1, 15), D(2026, 9, 30)) for c in old[:6]}

# ---------- читатели ----------
CATS = {1: 'Учащийся', 2: 'Студент', 3: 'Работающий', 4: 'Пенсионер'}
CAT_W = {1: .18, 2: .2, 3: .42, 4: .2}
FAV = {1: [8, 6, 5, 1], 2: [5, 3, 2, 9, 11, 6], 3: [4, 3, 11, 12, 9, 2], 4: [1, 4, 10, 12, 7, 2]}
MALE = ['Александр', 'Дмитрий', 'Максим', 'Сергей', 'Андрей', 'Алексей', 'Артём', 'Илья', 'Кирилл',
        'Михаил', 'Никита', 'Иван', 'Егор', 'Роман', 'Павел', 'Владимир', 'Николай', 'Олег', 'Виктор']
FEMALE = ['Анна', 'Мария', 'Елена', 'Ольга', 'Наталья', 'Екатерина', 'Татьяна', 'Ирина', 'Дарья',
          'Анастасия', 'Светлана', 'Юлия', 'Полина', 'Виктория', 'Ксения', 'Людмила', 'Алина', 'Галина']
SURN = ['Иванов', 'Смирнов', 'Кузнецов', 'Попов', 'Васильев', 'Петров', 'Соколов', 'Михайлов',
        'Новиков', 'Фёдоров', 'Морозов', 'Волков', 'Алексеев', 'Лебедев', 'Семёнов', 'Егоров',
        'Павлов', 'Козлов', 'Степанов', 'Николаев', 'Орлов', 'Андреев', 'Макаров', 'Никитин',
        'Захаров', 'Зайцев', 'Соловьёв', 'Борисов', 'Яковлев', 'Григорьев', 'Романов', 'Воробьёв']
PATR = ['Александров', 'Дмитриев', 'Сергеев', 'Андреев', 'Алексеев', 'Иванов', 'Михайлов',
        'Николаев', 'Викторов', 'Владимиров', 'Олегов', 'Павлов']
TRANSL = dict(zip('абвгдеёжзийклмнопрстуфхцчшщъыьэюя',
                  ['a','b','v','g','d','e','e','zh','z','i','y','k','l','m','n','o','p','r','s','t','u','f',
                   'h','ts','ch','sh','sch','','y','','e','yu','ya']))
def tr(s):
    return ''.join(TRANSL.get(ch, ch) for ch in s.lower())

readers = []
NREAD = 430
for i in range(1, NREAD + 1):
    cat = R.choices(list(CAT_W), weights=list(CAT_W.values()))[0]
    fem = R.random() < 0.6
    fn = R.choice(FEMALE if fem else MALE)
    ln = R.choice(SURN) + ('а' if fem else '')
    pt = R.choice(PATR) + ('на' if fem else 'ич')
    age = {1: (11, 17), 2: (18, 23), 3: (24, 62), 4: (60, 82)}[cat]
    bd = rand_date(D(2026 - age[1], 1, 1), D(2026 - age[0], 6, 30))
    reg = rand_date(D(2016, 1, 10), D(2024, 10, 30)) if R.random() < 0.75 else rand_date(START, D(2026, 9, 30))
    reg = next_open(reg)
    if cat == 1:
        reg = max(reg, D(bd.year + 7, 9, 1))
    favs = R.sample(FAV[cat], 2)
    if R.random() < 0.35:
        favs.append(R.randint(1, 12))
    email = None if R.random() < 0.25 else f'{tr(fn)[0]}.{tr(ln)}{R.randint(1, 99)}@{R.choice(["mail.ru", "yandex.ru", "gmail.com"])}'
    phone = None if R.random() < 0.1 else '+79' + ''.join(str(R.randint(0, 9)) for _ in range(9))
    readers.append(dict(reader_id=i, card_number=f'Ч-{i:06d}', last_name=ln, first_name=fn, patronymic=pt,
                        birth_date=bd, email=email, phone=phone, category_id=cat, registered_on=reg,
                        closed_on=None, favs=sorted(set(favs)), act=math.exp(R.gauss(0, 0.75))))
# заявленные интересы
reader_genre = []
for r in readers:
    if R.random() < 0.65:
        decl = {g for g in r['favs'] if R.random() < 0.85}
        for g in (7, 9, 10):            # «желательные» интересы
            if R.random() < 0.22:
                decl.add(g)
        if R.random() < 0.1:
            decl.add(R.randint(1, 12))
        for g in sorted(decl):
            reader_genre.append(dict(reader_id=r['reader_id'], genre_id=g, noted_on=r['registered_on']))
# закрытие билетов
to_close = {r['reader_id']: rand_date(D(2025, 2, 1), D(2026, 9, 30))
            for r in R.sample([x for x in readers if x['registered_on'] < D(2024, 6, 1)], 14)}

# ---------- моделирование выдач ----------
SEASON = {1: .85, 2: 1.0, 3: 1.05, 4: 1.0, 5: .9, 6: .8, 7: .72, 8: .82, 9: 1.15, 10: 1.18, 11: 1.1, 12: 1.0}
BASE = 7.2
genre_w = defaultdict(float)
for b in books:
    g = next(x['genre_id'] for x in book_genre if x['book_id'] == b['book_id'] and x['is_primary'])
    b['genre'] = g
    genre_w[g] += b["hot"] ** 1.5
books_by_genre = defaultdict(list)
for b in books:
    books_by_genre[b['genre']].append(b)
# книги, где жанр второстепенный, тоже доступны через этот жанр (с меньшим весом)
sec_by_genre = defaultdict(list)
for x in book_genre:
    if not x['is_primary']:
        sec_by_genre[x['genre_id']].append(books[x['book_id'] - 1])

copies_by_book = defaultdict(list)
for c in copies:
    copies_by_book[c['book_id']].append(c)
copy_busy_until = {}          # copy_id -> дата, с которой экземпляр свободен (или None если на руках)
on_loan = {}                  # copy_id -> loan dict
loans, reservations, reviews = [], [], []
queue = defaultdict(deque)    # book_id -> очередь активных броней
open_by_reader = defaultdict(int)
read_by_reader = defaultdict(set)
active_res = set()            # (reader_id, book_id)
reviewed = set()
held = {}                     # copy_id -> (reservation, дата выдачи)

def copy_in_fund(c, d):
    return c['acquired_date'] <= d and (c['withdrawn_date'] is None or c['withdrawn_date'] > d)

def free_copy(book_id, d):
    for c in copies_by_book[book_id]:
        if copy_in_fund(c, d) and c['copy_id'] not in on_loan and c['copy_id'] not in held \
                and c['copy_id'] not in planned_withdraw_done:
            return c
    return None

planned_withdraw_done = set()

def plan_return(issue, due):
    u = R.random()
    if u < 0.60:   kind, days = 'normal', R.randint(4, 14)
    elif u < 0.82: kind, days = 'renew', R.randint(15, 28)
    elif u < 0.90: kind, days = 'renew', R.randint(29, 42)
    elif u < 0.994: kind, days = 'late', 14 + R.randint(1, 35)
    else:          kind, days = 'lost', None
    return kind, days

def issue_loan(c, r, d):
    due = d + dt.timedelta(days=14)
    kind, days = plan_return(d, due)
    ln = dict(loan_id=None, copy_id=c['copy_id'], book_id=c['book_id'], reader_id=r['reader_id'],
              issue_date=d, due_date=due, return_date=None, lost_on=None, renewal_count=0,
              kind=kind, want=(d + dt.timedelta(days=days)) if days else None)
    loans.append(ln)
    on_loan[c['copy_id']] = ln
    open_by_reader[r['reader_id']] += 1
    read_by_reader[r['reader_id']].add(c['book_id'])

def close_loan(ln, d, lost=False):
    if lost:
        ln['lost_on'] = d
        c = copies[ln['copy_id'] - 1]
        c['status'] = 'withdrawn'; c['withdrawn_date'] = d; c['withdraw_reason'] = 'lost'
    else:
        ln['return_date'] = d
    del on_loan[ln['copy_id']]
    open_by_reader[ln['reader_id']] -= 1
    if not lost:
        b = books[ln['book_id'] - 1]
        if R.random() < 0.10 + 0.012 * b['hot'] and (ln['reader_id'], ln['book_id']) not in reviewed:
            rd = d + dt.timedelta(days=R.randint(0, 6))
            if rd <= SNAP:
                sc = int(round(R.gauss(quality[ln['book_id']], 0.85)))
                reviews.append(dict(reader_id=ln['reader_id'], book_id=ln['book_id'],
                                    score=min(5, max(1, sc)), reviewed_on=rd))
                reviewed.add((ln['reader_id'], ln['book_id']))
        give_to_queue(copies[ln['copy_id'] - 1], d)

def give_to_queue(c, d):
    q = queue[c['book_id']]
    while q:
        res = q.popleft()
        rdr = readers[res['reader_id'] - 1]
        if rdr['closed_on'] is not None:
            res['status'] = 'cancelled'; res['closed_on'] = d
            active_res.discard((res['reader_id'], res['book_id']))
            continue
        if R.random() < 0.1:                   # не пришёл за книгой
            res['status'] = 'expired'; res['closed_on'] = d + dt.timedelta(days=5)
            active_res.discard((res['reader_id'], res['book_id']))
            held[c['copy_id']] = (None, d + dt.timedelta(days=5))
            return
        held[c['copy_id']] = (res, next_open(d + dt.timedelta(days=R.randint(1, 3))))
        return

loan_requests = refusals = 0
REQ = []                      # (дата обращения, 1 - если свободного экземпляра не было)
for d in daterange(WARM, SNAP):
    # плановое списание ветхих
    for cid, wd in planned_withdraw.items():
        if cid not in planned_withdraw_done and d >= wd and cid not in on_loan and cid not in held:
            c = copies[cid - 1]
            c['status'] = 'withdrawn'; c['withdrawn_date'] = d; c['withdraw_reason'] = 'worn'
            planned_withdraw_done.add(cid)
    # закрытие билетов
    for rid, cd in to_close.items():
        r = readers[rid - 1]
        if r['closed_on'] is None and d >= cd and open_by_reader[rid] == 0 and is_open(d):
            r['closed_on'] = d
            for (rr, bb) in list(active_res):
                if rr == rid:
                    for res in queue[bb]:
                        if res['reader_id'] == rid:
                            res['status'] = 'cancelled'; res['closed_on'] = d
                    queue[bb] = deque(x for x in queue[bb] if x['reader_id'] != rid)
                    active_res.discard((rr, bb))
    # продления, возвраты, утраты
    for ln in list(on_loan.values()):
        if ln['kind'] == 'lost':
            if d == ln['due_date'] + dt.timedelta(days=45):
                close_loan(ln, d, lost=True)
            continue
        if d == ln['due_date'] and ln['want'] > d:
            if ln['kind'] == 'renew' and not queue[ln['book_id']] and ln['renewal_count'] < 2:
                ln['renewal_count'] += 1
                ln['due_date'] = d + dt.timedelta(days=14)
            elif ln['kind'] == 'renew':
                ln['want'] = d
        if ln['want'] is not None and d >= ln['want'] and is_open(d):
            close_loan(ln, d)
    # выдача по броням
    for cid, (res, when) in list(held.items()):
        if d >= when and is_open(d):
            del held[cid]
            c = copies[cid - 1]
            if res is not None:
                r = readers[res['reader_id'] - 1]
                res['status'] = 'fulfilled'; res['closed_on'] = d
                active_res.discard((res['reader_id'], res['book_id']))
                if copy_in_fund(c, d):
                    issue_loan(c, r, d)
                    continue
            give_to_queue(c, d)
    # отмена давних броней
    for bid, q in queue.items():
        for res in list(q):
            if (d - res['created_on']).days > 75 and R.random() < 0.03:
                res['status'] = 'cancelled'; res['closed_on'] = d
                q.remove(res); active_res.discard((res['reader_id'], res['book_id']))
    if not is_open(d):
        continue
    years = (d - START).days / 365.0
    lam = BASE * SEASON[d.month] * (1 + 0.12 * years) * (1.0 if d.weekday() != 5 else 1.35)
    n = sum(1 for _ in range(60) if R.random() < lam / 60)
    active = [r for r in readers if r['registered_on'] <= d and r['closed_on'] is None
              and open_by_reader[r['reader_id']] < 5]
    if not active:
        continue
    aw = [r['act'] for r in active]
    for _ in range(n):
        r = R.choices(active, weights=aw)[0]
        for attempt in range(3):
            if R.random() < 0.72:
                g = R.choice(r['favs'])
            else:
                g = R.choices(list(genre_w), weights=list(genre_w.values()))[0]
            pool = books_by_genre[g] + sec_by_genre[g]
            pool = [b for b in pool if any(c['acquired_date'] <= d for c in copies_by_book[b['book_id']])]
            w = [b["hot"] ** 1.5 * (1.0 if b['genre'] == g else 0.5) for b in pool]
            b = R.choices(pool, weights=w)[0]
            if b['book_id'] not in read_by_reader[r['reader_id']] or R.random() < 0.05:
                break
        loan_requests += 1
        REQ.append([d, 0])
        c = free_copy(b['book_id'], d)
        if c:
            issue_loan(c, r, d)
        else:
            refusals += 1
            REQ[-1][1] = 1
            key = (r['reader_id'], b['book_id'])
            holding = any(l['reader_id'] == r['reader_id'] and l['book_id'] == b['book_id'] for l in on_loan.values())
            if key not in active_res and not holding and R.random() < 0.55 \
                    and any(copy_in_fund(x, d) for x in copies_by_book[b['book_id']]):
                res = dict(reservation_id=None, reader_id=r['reader_id'], book_id=b['book_id'],
                           created_on=d, status='active', closed_on=None)
                reservations.append(res); queue[b['book_id']].append(res); active_res.add(key)

# ---------- отбор периода и нумерация ----------
loans = [l for l in loans if l['issue_date'] >= START]
loans.sort(key=lambda l: (l['issue_date'], l['copy_id']))
for i, l in enumerate(loans, 1):
    l['loan_id'] = i
reservations = [x for x in reservations if x['created_on'] >= START]
for x in reservations:
    if x['closed_on'] is not None and x['closed_on'] > SNAP:
        x['status'] = 'active'; x['closed_on'] = None
reservations.sort(key=lambda x: (x['created_on'], x['reader_id'], x['book_id']))
for i, x in enumerate(reservations, 1):
    x['reservation_id'] = i
reviews = [x for x in reviews if x['reviewed_on'] >= START]
# проверка уникальности отзывов
assert len({(x['reader_id'], x['book_id']) for x in reviews}) == len(reviews)

print('books', len(books), 'editions', len(editions), 'copies', len(copies))
print('readers', len(readers), 'loans', len(loans), 'reservations', len(reservations), 'reviews', len(reviews))
print('requests', loan_requests, 'refusals', refusals)
# обращения, отказы и брони по отчётным периодам (то, что база данных не видит целиком)
for a, b in [(START, D(2025, 11, 1)), (D(2025, 11, 1), SNAP + dt.timedelta(days=1))]:
    rq = [x for x in REQ if a <= x[0] < b]
    nres = sum(1 for x in reservations if a <= x['created_on'] < b)
    print(f'{a} – {b - dt.timedelta(days=1)}: обращений {len(rq)}, без книги {sum(x[1] for x in rq)}, броней {nres}')
print('open loans', sum(1 for l in loans if l['return_date'] is None and l['lost_on'] is None),
      'lost', sum(1 for l in loans if l['lost_on']), 'active res', sum(1 for x in reservations if x['status'] == 'active'))

# ---------- эталонная база ----------
if os.path.exists(f'{OUT}/truth.sqlite'):
    os.remove(f'{OUT}/truth.sqlite')
db = sqlite3.connect(f'{OUT}/truth.sqlite')
def put(name, rows, cols):
    db.execute(f'CREATE TABLE {name} ({", ".join(cols)})')
    db.executemany(f'INSERT INTO {name} VALUES ({",".join("?"*len(cols))})',
                   [[(r[c].isoformat() if isinstance(r[c], dt.date) else r[c]) for c in cols] for r in rows])
put('genre', [dict(genre_id=k, name=v) for k, v in genres.items()], ['genre_id', 'name'])
put('reader_category', [dict(category_id=k, name=v) for k, v in CATS.items()], ['category_id', 'name'])
put('author', authors, ['author_id', 'last_name', 'first_name', 'patronymic', 'birth_year', 'country'])
put('publisher', publishers, ['publisher_id', 'name', 'city'])
put('book', books, ['book_id', 'title', 'first_pub_year', 'hot', 'mark'])
put('book_author', book_author, ['book_id', 'author_id', 'author_position'])
put('book_genre', book_genre, ['book_id', 'genre_id', 'is_primary'])
put('edition', editions, ['edition_id', 'book_id', 'publisher_id', 'isbn', 'pub_year', 'pages'])
put('copy', copies, ['copy_id', 'edition_id', 'inventory_no', 'acquired_date', 'price', 'status',
                     'withdrawn_date', 'withdraw_reason'])
put('reader', readers, ['reader_id', 'card_number', 'last_name', 'first_name', 'patronymic', 'birth_date',
                        'email', 'phone', 'category_id', 'registered_on', 'closed_on'])
put('reader_genre', reader_genre, ['reader_id', 'genre_id', 'noted_on'])
put('loan', loans, ['loan_id', 'copy_id', 'reader_id', 'issue_date', 'due_date', 'return_date', 'lost_on',
                    'renewal_count'])
put('reservation', reservations, ['reservation_id', 'reader_id', 'book_id', 'created_on', 'status', 'closed_on'])
put('review', reviews, ['reader_id', 'book_id', 'score', 'reviewed_on'])
db.commit()

import pickle
pickle.dump(dict(authors=authors, books=books, book_author=book_author, book_genre=book_genre,
                 editions=editions, copies=copies, publishers=publishers, readers=readers,
                 reader_genre=reader_genre, loans=loans, reservations=reservations, reviews=reviews,
                 genres=genres, cats=CATS), open(f'{OUT}/truth.pkl', 'wb'))
