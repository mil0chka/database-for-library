# -*- coding: utf-8 -*-
"""Формирует «выгрузку старой АБИС» в CSV с типичными дефектами данных.
Дефекты подобраны так, чтобы их исправляли простые UPDATE с TRIM, REPLACE, LPAD и STR_TO_DATE.
Все дефекты подсчитываются, чтобы потом сверить с результатом очистки."""
import pickle, csv, random, os, datetime as dt
from collections import Counter

T = pickle.load(open('out/truth.pkl', 'rb'))
R = random.Random(777)
OUT = 'out/data'
os.makedirs(OUT, exist_ok=True)
for f in os.listdir(OUT):
    os.remove(os.path.join(OUT, f))
stats = Counter()

def ru(d):  return d.strftime('%d.%m.%Y') if d else ''
def iso(d): return d.isoformat() if d else ''

def w(name, header, rows):
    with open(f'{OUT}/{name}', 'w', encoding='utf-8', newline='') as f:
        wr = csv.writer(f, delimiter=';', quotechar='"', quoting=csv.QUOTE_MINIMAL, lineterminator='\n')
        wr.writerow(header)
        wr.writerows(rows)

genres = T['genres']
pubs = {p['publisher_id']: p for p in T['publishers']}
books = {b['book_id']: b for b in T['books']}
eds = {e['edition_id']: e for e in T['editions']}

# ---- авторы: номер записи старой системы = author_id; лишние пробелы в фамилиях ----
def spaces(s):
    if s and R.random() < 0.1:
        stats['author_spaces'] += 1
        return '  ' + s + ' '
    return s or ''
w('authors.csv', ['author_no', 'last_name', 'first_name', 'patronymic', 'birth_year', 'country'],
  [[a['author_id'], spaces(a['last_name']), a['first_name'] or '', a['patronymic'] or '', a['birth_year'] or '',
    a['country'] or ''] for a in T['authors']])

# ---- связи книга–автор ----
w('book_authors.csv', ['record_no', 'author_no', 'position'],
  [[x['book_id'], x['author_id'], x['author_position']]
   for x in sorted(T['book_author'], key=lambda r: (r['book_id'], r['author_position']))])

# ---- связи книга–жанр: регистр и сокращения ----
GENRE_ALIAS = {9: 'Научпоп', 8: 'Детская'}
def genre_variant(g):
    name = genres[g]
    v = R.random()
    if g in GENRE_ALIAS and v < 0.25:
        stats['genre_alias'] += 1
        return GENRE_ALIAS[g]
    if v < 0.33:
        stats['genre_case'] += 1
        return name.lower()
    return name
w('book_genres.csv', ['record_no', 'genre', 'is_main'],
  [[x['book_id'], genre_variant(x['genre_id']), 'да' if x['is_primary'] else 'нет']
   for x in sorted(T['book_genre'], key=lambda r: (r['book_id'], -r['is_primary'], r['genre_id']))])

# ---- каталог по экземплярам ----
def isbn_variant(x):
    if not x:
        return R.choice(['', '', 'б/н', '-'])
    v = R.random()
    hy = f'{x[:3]}-{x[3]}-{x[4:7]}-{x[7:12]}-{x[12]}'
    if v < 0.45: return hy
    if v < 0.70: stats['isbn_digits'] += 1; return x
    if v < 0.85: stats['isbn_spaces'] += 1; return hy.replace('-', ' ')
    stats['isbn_prefix'] += 1
    return 'ISBN ' + hy

def title_variant(t):
    if R.random() < 0.08:
        stats['title_spaces'] += 1
        return ' ' + t.replace(' ', '  ', 1) + ' '
    return t

def pub_variant(p):
    name, city = p['name'], p['city']
    if R.random() < 0.15:
        stats['pub_prefix'] += 1
        name = 'Издательство ' + name
    if city == 'Москва' and R.random() < 0.3:
        stats['city_abbr'] += 1; city = 'М.'
    elif city == 'Санкт-Петербург' and R.random() < 0.3:
        stats['city_abbr'] += 1; city = 'СПб.'
    elif city == 'Ленинград' and R.random() < 0.3:
        stats['city_abbr'] += 1; city = 'Л.'
    return name, city

STATUS = {'available': 'в фонде', 'repair': 'в ремонте', 'withdrawn': 'списан'}
REASON = {'worn': 'ветхость', 'lost': 'утеря', 'outdated': 'устарел', None: ''}
cat_rows = []
for c in T['copies']:
    e = eds[c['edition_id']]; b = books[e['book_id']]
    pn, pc = pub_variant(pubs[e['publisher_id']])
    acq = c['acquired_date']
    if R.random() < 0.1:
        stats['acq_iso'] += 1; acq_s = iso(acq)
    else:
        acq_s = ru(acq)
    price = '' if c['price'] is None else (f"{c['price']:.2f}".replace('.', ',') if R.random() < 0.7 else f"{c['price']:.0f}")
    cat_rows.append([b['book_id'], title_variant(b['title']), b['first_pub_year'] or '',
                     pn, pc, e['pub_year'], isbn_variant(e['isbn']), e['pages'],
                     c['inventory_no'], acq_s, price, STATUS[c['status']], ru(c['withdrawn_date']),
                     REASON[c['withdraw_reason']], c['edition_id']])
# неправильный ISBN (лишняя цифра) в одной строке издания, у которого есть и другие экземпляры
multi = [r for r in cat_rows if r[6] and r[6][0] in '9I' and sum(1 for q in cat_rows if q[14] == r[14]) >= 2]
bad = R.choice(multi)
bad[6] = bad[6] + '7'
stats['isbn_bad_len'] = 1
w('catalog.csv', ['record_no', 'title', 'first_pub_year', 'publisher', 'city', 'pub_year',
                  'isbn', 'pages', 'inventory_no', 'acquired', 'price', 'status', 'withdrawn', 'withdraw_reason'],
  [r[:14] for r in cat_rows])

# ---- читатели ----
CATS = T['cats']
def phone_variant(p):
    if not p: return ''
    d = p[2:]
    v = R.random()
    if v < 0.4: return p
    stats['phone_format'] += 1
    if v < 0.65: return f'8{d}'
    if v < 0.85: return f'+7 ({d[:3]}) {d[3:6]}-{d[6:8]}-{d[8:]}'
    return f'8-{d[:3]}-{d[3:6]}-{d[6:8]}-{d[8:]}'
rd_rows = []
for r in T['readers']:
    em = r['email'] or ''
    if em and R.random() < 0.12:
        stats['email_case'] += 1; em = ' ' + em.upper()
    cat = CATS[r['category_id']]
    if R.random() < 0.1:
        stats['category_case'] += 1; cat = cat.lower()
    rd_rows.append([r['card_number'], r['last_name'], r['first_name'], r['patronymic'] or '', ru(r['birth_date']),
                    em, phone_variant(r['phone']), cat, ru(r['registered_on']), ru(r['closed_on'])])
w('readers.csv', ['card_number', 'last_name', 'first_name', 'patronymic', 'birth_date', 'email', 'phone',
                  'category', 'registered_on', 'closed_on'], rd_rows)

card = {r['reader_id']: r['card_number'] for r in T['readers']}
def card_variant(c):
    v = R.random()
    if v < 0.88: return c
    stats['card_format'] += 1
    n = int(c[2:])
    return R.choice([f'Ч-{n}', f'ч-{n:06d}', f'Ч{n:06d}', f' Ч-{n:06d} '])

w('interests.csv', ['card_number', 'genre', 'noted_on'],
  [[card_variant(card[x['reader_id']]), genre_variant(x['genre_id']), ru(x['noted_on'])] for x in T['reader_genre']])

# ---- выдачи (даты ГГГГ-ММ-ДД, часть строк – ДД.ММ.ГГГГ) ----
inv = {c['copy_id']: c['inventory_no'] for c in T['copies']}
def d_variant(d):
    if not d: return ''
    if R.random() < 0.06:
        stats['loan_date_ru'] += 1; return ru(d)
    return iso(d)
ln_rows = [[inv[l['copy_id']], card_variant(card[l['reader_id']]), d_variant(l['issue_date']),
            d_variant(l['due_date']), d_variant(l['return_date']), d_variant(l['lost_on']), l['renewal_count']]
           for l in T['loans']]
dups = R.sample(ln_rows, 37)                       # повторная выгрузка части строк
stats['loan_duplicates'] = len(dups)
ghost = []                                         # экземпляры, которых нет в каталоге
for i in range(5):
    d = dt.date(2025, 1, 10) + dt.timedelta(days=R.randint(0, 500))
    ghost.append(['0' + str(R.randint(10000, 99999)), card[R.randint(1, 430)], iso(d),
                  iso(d + dt.timedelta(days=14)), iso(d + dt.timedelta(days=9)), '', 0])
stats['loan_unknown_copy'] = 5
swap = []                                          # возврат раньше выдачи
for i in range(3):
    c = R.choice(T['copies']); d = dt.date(2025, 3, 3) + dt.timedelta(days=R.randint(0, 400))
    swap.append([c['inventory_no'], card[R.randint(1, 430)], iso(d), iso(d + dt.timedelta(days=14)),
                 iso(d - dt.timedelta(days=R.randint(20, 40))), '', 0])
stats['loan_bad_dates'] = 3
allrows = ln_rows + [r[:] for r in dups] + ghost + swap
R.shuffle(allrows)
w('loans.csv', ['inventory_no', 'card_number', 'issue_date', 'due_date', 'return_date', 'lost_on', 'renewals'], allrows)

# ---- брони ----
RS = {'active': 'активна', 'fulfilled': 'выдана', 'cancelled': 'отменена', 'expired': 'истекла'}
w('reservations.csv', ['card_number', 'record_no', 'created_on', 'status', 'closed_on'],
  [[card_variant(card[x['reader_id']]), x['book_id'], ru(x['created_on']), RS[x['status']], ru(x['closed_on'])]
   for x in T['reservations']])

# ---- оценки ----
rv_rows = [[card_variant(card[x['reader_id']]), x['book_id'], x['score'], ru(x['reviewed_on'])] for x in T['reviews']]
taken = {(x['reader_id'], x['book_id']) for x in T['reviews']}
bad_sc = []
while len(bad_sc) < 4:
    rid, bid = R.randint(1, 430), R.randint(1, 177)
    if (rid, bid) in taken: continue
    taken.add((rid, bid))
    bad_sc.append([card[rid], bid, R.choice([0, 6, 10]), ru(dt.date(2025, 5, 5) + dt.timedelta(days=R.randint(0, 300)))])
stats['review_bad_score'] = 4
allrv = rv_rows + bad_sc
R.shuffle(allrv)
w('reviews.csv', ['card_number', 'record_no', 'score', 'reviewed_on'], allrv)

print(dict(stats))
for f in sorted(os.listdir(OUT)):
    n = sum(1 for _ in open(f'{OUT}/{f}', encoding='utf-8')) - 1
    print(f, n)
pickle.dump(dict(stats), open('out/dirty_stats.pkl', 'wb'))
