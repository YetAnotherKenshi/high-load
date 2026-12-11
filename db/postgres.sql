-- PostgreSQL. Один write-shard обслуживает город. Идентификаторы поездок
-- содержат маршрут до шарда либо передаются вместе с доверенным cityId.
-- Один вызов функции = один запрос протокола и одна транзакция.
CREATE TABLE fares (
  city_id text PRIMARY KEY, currency char(3) NOT NULL, base_minor bigint NOT NULL,
  per_km_minor bigint NOT NULL
);
CREATE TABLE drivers (id uuid PRIMARY KEY, vehicle text NOT NULL);
CREATE TABLE rides (
  id uuid PRIMARY KEY, city_id text NOT NULL, cell text NOT NULL,
  passenger_id uuid NOT NULL, request_key uuid NOT NULL, request_hash text NOT NULL,
  pickup jsonb NOT NULL, destination jsonb NOT NULL, billing_ref text NOT NULL,
  driver_id uuid REFERENCES drivers(id), status text NOT NULL
    CHECK (status IN ('searching','assigned','completed','cancelled')),
  currency char(3) NOT NULL, base_minor bigint NOT NULL, per_km_minor bigint NOT NULL,
  quote_minor bigint NOT NULL, final_m integer CHECK (final_m >= 0),
  created_at timestamptz NOT NULL DEFAULT now(), assigned_at timestamptz,
  UNIQUE(passenger_id,request_key)
);
CREATE UNIQUE INDEX one_active_ride ON rides(driver_id) WHERE status='assigned';
CREATE INDEX ride_history ON rides(passenger_id,created_at DESC);
CREATE INDEX recent_demand ON rides(city_id,cell,created_at);
CREATE TABLE offers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), ride_id uuid NOT NULL REFERENCES rides(id),
  driver_id uuid NOT NULL REFERENCES drivers(id), expires_at timestamptz NOT NULL,
  decision text CHECK (decision IN ('accept','decline','expired')),
  UNIQUE(ride_id,driver_id)
);
CREATE UNIQUE INDEX one_open_offer ON offers(ride_id) WHERE decision IS NULL;
CREATE INDEX driver_mailbox ON offers(driver_id,expires_at) WHERE decision IS NULL;
CREATE TABLE payments (
  ride_id uuid PRIMARY KEY REFERENCES rides(id), amount_minor bigint NOT NULL CHECK(amount_minor>=0),
  currency char(3) NOT NULL, state text NOT NULL CHECK(state IN ('pending','paid','declined')),
  receipt text, CHECK (state<>'paid' OR receipt IS NOT NULL)
);
-- Одно сообщение на (kind,ride_id). Столбцы конвертируются в JSON по jobs.schema.json.
CREATE TABLE jobs (
  kind text CHECK (kind IN ('MatchDue','ChargeDue')), ride_id uuid REFERENCES rides(id),
  city_id text NOT NULL, generation bigint NOT NULL DEFAULT 1,
  ready_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(kind,ride_id)
);
CREATE INDEX due_jobs ON jobs(city_id,ready_at);

-- 4a createOrder. Аргументы передаёт API из проверенного токена цены и авторизации.
CREATE FUNCTION createOrder(r uuid,c text,cell_id text,p uuid,k uuid,h text,src jsonb,
 dst jsonb,bill text,cur char(3),base bigint,km bigint,q bigint)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE result uuid; previous text;
BEGIN
 INSERT INTO rides(id,city_id,cell,passenger_id,request_key,request_hash,pickup,destination,
   billing_ref,status,currency,base_minor,per_km_minor,quote_minor)
 VALUES(r,c,cell_id,p,k,h,src,dst,bill,'searching',cur,base,km,q)
 ON CONFLICT(passenger_id,request_key) DO NOTHING RETURNING id INTO result;
 IF result IS NOT NULL THEN
   INSERT INTO jobs(kind,ride_id,city_id) VALUES('MatchDue',result,c);
 ELSE
   SELECT id,request_hash INTO STRICT result,previous FROM rides
   WHERE passenger_id=p AND request_key=k;
   IF previous<>h THEN RAISE EXCEPTION 'key reused' USING ERRCODE='P0001'; END IF;
 END IF;
 RETURN result;
END $$;

CREATE VIEW ride_card AS
 SELECT r.id,r.city_id,r.passenger_id,r.status,r.pickup,r.destination,r.driver_id,d.vehicle,
   r.created_at,r.assigned_at,r.currency,coalesce(p.amount_minor,r.quote_minor) AS amount_minor,
   p.state AS payment_state,p.receipt
 FROM rides r LEFT JOIN drivers d ON d.id=r.driver_id LEFT JOIN payments p ON p.ride_id=r.id;

-- 4b readOrder. Только владелец, короткоживущий билет подписывает API.
CREATE FUNCTION readOrder(r uuid,p uuid) RETURNS SETOF ride_card LANGUAGE sql STABLE AS $$
 SELECT * FROM ride_card WHERE id=r AND passenger_id=p
$$;
-- 4c readOffer.
CREATE FUNCTION readOffer(d uuid) RETURNS TABLE(offer_id uuid,ride_id uuid,pickup jsonb,
 destination jsonb,expires_at timestamptz) LANGUAGE sql STABLE AS $$
 SELECT o.id,r.id,r.pickup,r.destination,o.expires_at FROM offers o JOIN rides r ON r.id=o.ride_id
 WHERE o.driver_id=d AND o.decision IS NULL AND o.expires_at>now() AND r.status='searching'
 ORDER BY o.expires_at LIMIT 1
$$;
-- 4d recordDecision. Блокировки в порядке ride -> offer -> job у всех писателей.
-- Ограничение one_active_ride — окончательная защита при конкуренции двух заказов.
CREATE FUNCTION recordDecision(o uuid,d uuid,v text) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE f offers; r rides;
BEGIN
 SELECT * INTO STRICT r FROM rides WHERE id=(SELECT ride_id FROM offers WHERE id=o AND driver_id=d) FOR UPDATE;
 SELECT * INTO STRICT f FROM offers WHERE id=o AND driver_id=d FOR UPDATE;
 IF f.decision=v THEN RETURN r.id; END IF;
 IF v NOT IN ('accept','decline') OR f.decision IS NOT NULL OR r.status<>'searching' OR f.expires_at<=clock_timestamp()
 THEN RAISE EXCEPTION 'offer conflict' USING ERRCODE='P0001'; END IF;
 UPDATE offers SET decision=v WHERE id=o;
 IF v='accept' THEN
   UPDATE rides SET status='assigned',driver_id=d,assigned_at=clock_timestamp() WHERE id=r.id;
   DELETE FROM jobs WHERE ride_id=r.id AND kind='MatchDue';
 ELSE
   UPDATE jobs SET ready_at=now(),generation=generation+1 WHERE ride_id=r.id AND kind='MatchDue';
 END IF;
 RETURN r.id;
END $$;
-- API выполняет эту обёртку одним вызовом для выдачи точек и билета водителю.
CREATE FUNCTION decideWithRoute(o uuid,d uuid,v text) RETURNS TABLE(ride_id uuid,pickup jsonb,destination jsonb)
 LANGUAGE plpgsql AS $$
DECLARE r uuid;
BEGIN
 r:=recordDecision(o,d,v);
 RETURN QUERY SELECT x.id,x.pickup,x.destination FROM rides x WHERE x.id=r;
END $$;

-- 4e fareInputs. Тариф и число запросов подбора за 5 минут в ячейке подачи.
CREATE FUNCTION fareInputs(c text,cell_id text) RETURNS TABLE(cur char(3),base bigint,km bigint,demand bigint)
LANGUAGE sql STABLE AS $$
 SELECT f.currency,f.base_minor,f.per_km_minor,
  (SELECT count(*) FROM rides WHERE city_id=c AND cell=cell_id AND created_at>=now()-interval '5 min')
 FROM fares f WHERE f.city_id=c
$$;
-- 4f prepareFinish. Первый вызов закрепляет дистанцию, сумму и резервное задание.
CREATE FUNCTION prepareFinish(r uuid,d uuid,metres integer) RETURNS TABLE(card jsonb,bill text)
LANGUAGE plpgsql AS $$
DECLARE x rides; amt bigint;
BEGIN
 SELECT * INTO STRICT x FROM rides WHERE id=r AND driver_id=d FOR UPDATE;
 IF metres<0 OR x.status NOT IN ('assigned','completed') OR (x.final_m IS NOT NULL AND x.final_m<>metres)
 THEN RAISE EXCEPTION 'finish conflict' USING ERRCODE='P0001'; END IF;
 IF x.status='assigned' THEN
   amt:=x.base_minor+round(x.per_km_minor*metres::numeric/1000);
   UPDATE rides SET status='completed',final_m=metres WHERE id=r;
   INSERT INTO payments VALUES(r,amt,x.currency,'pending',NULL);
   INSERT INTO jobs(kind,ride_id,city_id,ready_at) VALUES('ChargeDue',r,x.city_id,now()+interval '5 seconds');
 END IF;
 RETURN QUERY SELECT to_jsonb(rc),x.billing_ref FROM ride_card rc WHERE rc.id=r;
END $$;
-- 4g / 8c applyCharge. И синхронный путь, и worker пишут один терминальный исход.
CREATE FUNCTION applyCharge(r uuid,amount bigint,cur char(3),outcome text,receipt_id text)
RETURNS SETOF ride_card LANGUAGE plpgsql AS $$
DECLARE p payments;
BEGIN
 SELECT * INTO STRICT p FROM payments WHERE ride_id=r FOR UPDATE;
 IF outcome NOT IN ('paid','declined') OR p.amount_minor<>amount OR p.currency<>cur
 OR (p.state<>'pending' AND (p.state<>outcome OR p.receipt IS DISTINCT FROM receipt_id))
 THEN RAISE EXCEPTION 'payment conflict' USING ERRCODE='P0001'; END IF;
 UPDATE payments SET state=outcome,receipt=receipt_id WHERE ride_id=r AND state='pending';
 DELETE FROM jobs WHERE ride_id=r AND kind='ChargeDue';
 RETURN QUERY SELECT * FROM ride_card WHERE id=r;
END $$;
-- 4h historyPage. Город выбран при маршрутизации.
CREATE FUNCTION historyPage(p uuid) RETURNS SETOF ride_card LANGUAGE sql STABLE AS $$
 SELECT * FROM ride_card WHERE passenger_id=p ORDER BY created_at DESC LIMIT 20
$$;
-- 4i supportCard. Роль оператора и городской доступ проверены API.
CREATE FUNCTION supportCard(r uuid) RETURNS SETOF ride_card LANGUAGE sql STABLE AS $$
 SELECT * FROM ride_card WHERE id=r
$$;
-- 8a claimJobs. Забрать до 100 готовых заданий города, включая истёкшие аренды.
-- Ответ содержит тело сообщения и данные для обработки без второго чтения.
CREATE FUNCTION claimJobs(c text) RETURNS TABLE(kind text,ride_id uuid,city_id text,
 generation bigint,pickup jsonb,bill text,amount bigint,cur char(3)) LANGUAGE sql AS $$
 WITH due AS (
  SELECT j.kind,j.ride_id FROM jobs j WHERE j.city_id=c AND j.ready_at<=now()
  ORDER BY j.ready_at LIMIT 100 FOR UPDATE SKIP LOCKED
 ), leased AS (
  UPDATE jobs j SET generation=j.generation+1,ready_at=now()+interval '10 seconds'
  FROM due WHERE (j.kind,j.ride_id)=(due.kind,due.ride_id) RETURNING j.*
 )
 SELECT l.kind,l.ride_id,l.city_id,l.generation,r.pickup,r.billing_ref,p.amount_minor,r.currency
 FROM leased l JOIN rides r ON r.id=l.ride_id LEFT JOIN payments p ON p.ride_id=l.ride_id
$$;
-- 8b issueOffer. На повтор старого generation — no-op. При пустой выдаче повтор через секунду.
CREATE FUNCTION issueOffer(r uuid,g bigint,candidates uuid[]) RETURNS void LANGUAGE plpgsql AS $$
DECLARE x rides; j jobs; d uuid; until_at timestamptz;
BEGIN
 SELECT * INTO STRICT x FROM rides WHERE id=r FOR UPDATE;
 SELECT * INTO j FROM jobs WHERE kind='MatchDue' AND ride_id=r FOR UPDATE;
 IF NOT FOUND OR j.generation<>g OR x.status<>'searching' THEN RETURN; END IF;
 UPDATE offers SET decision='expired' WHERE ride_id=r AND decision IS NULL AND expires_at<=clock_timestamp();
 IF EXISTS(SELECT 1 FROM offers WHERE ride_id=r AND decision IS NULL) THEN RETURN; END IF;
 SELECT a.id INTO d FROM unnest(candidates) WITH ORDINALITY AS a(id,ord)
 JOIN drivers dr ON dr.id=a.id
 WHERE NOT EXISTS(SELECT 1 FROM offers WHERE ride_id=r AND driver_id=a.id)
 AND NOT EXISTS(SELECT 1 FROM rides WHERE driver_id=a.id AND status='assigned')
 ORDER BY a.ord LIMIT 1;
 until_at:=clock_timestamp()+interval '17.8 seconds';
 IF d IS NOT NULL THEN INSERT INTO offers(ride_id,driver_id,expires_at) VALUES(r,d,until_at); END IF;
 UPDATE jobs SET generation=generation+1,
  ready_at=CASE WHEN d IS NULL THEN now()+interval '1 second' ELSE until_at END
 WHERE ride_id=r AND kind='MatchDue';
END $$;
