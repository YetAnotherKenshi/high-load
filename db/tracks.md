# tracks — история координат

Apache Cassandra, CQL. Одна партиция на поездку, в среднем 375 точек. NetworkTopologyStrategy с RF=3 в каждом из двух регионов. При штатном режиме запись EACH_QUORUM, чтение LOCAL_QUORUM. После изоляции отказавшего региона переключаем приём на LOCAL_QUORUM выжившего региона до восстановления реплик. Допустимая потеря трека ограничена двумя интервалами GPS при восстановлении после сбоя.

```sql
CREATE TABLE tracks_by_ride (
  ride_id uuid, measured_at timestamp, sample_id uuid,
  lat double, lon double,
  PRIMARY KEY ((ride_id), measured_at)
) WITH CLUSTERING ORDER BY (measured_at ASC);
```

| Связь | Операция и параметры | Эффект |
|---|---|---|
| 7 | `appendPoint` — `INSERT INTO tracks_by_ride (ride_id,measured_at,sample_id,lat,lon) VALUES (?,?,?,?,?) USING TTL ?` | Один водитель и одна точка на миллисекунду в поездке. Клиент повторяет исходный пакет без изменений. TTL в секундах до measured_at + 365 суток. Просроченный пакет отбрасывается, повтор не продлевает хранение. |
| 12 | `readTrack` — `SELECT measured_at,sample_id,lat,lon FROM tracks_by_ride WHERE ride_id=? AND measured_at>? LIMIT 400` | Для первой страницы нижняя граница — начало эпохи. Для следующей — последняя метка предыдущей страницы. |

[Синтаксис CQL](https://cassandra.apache.org/doc/latest/cassandra/developing/cql/dml.html)
