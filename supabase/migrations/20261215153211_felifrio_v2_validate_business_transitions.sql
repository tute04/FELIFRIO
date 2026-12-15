CREATE OR REPLACE FUNCTION public.felifrio_v2_validate_transition(o jsonb,a jsonb,n jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $validator$
DECLARE
 e jsonb:=o; m jsonb:=n->'movements'->0; t text:=a->>'type'; em jsonb:=jsonb_build_object('type',a->>'type');
 sku text:=a->>'sku'; cid text; i integer; j integer; c jsonb; p jsonb; orig jsonb; item jsonb; path text[];
 q numeric:=0; paid numeric:=0; sold numeric:=0; delivered numeric:=0; returned numeric:=0; amt numeric:=0; price numeric:=0;
 ds numeric:=0; cs numeric:=0; dd numeric:=0; cash numeric:=0; mode text; loc text; k text; x numeric;
BEGIN
 IF t IS NULL OR m->>'type' IS DISTINCT FROM t THEN RAISE EXCEPTION 'Tipo de operación inválido.' USING ERRCODE='22023'; END IF;
 IF t='client' THEN
  cid:=m->>'clientId'; mode:=a->>'modality';
  IF coalesce(cid,'')='' OR coalesce(btrim(a->>'name'),'')='' OR mode IS NULL OR mode NOT IN ('Consignación','Directa') THEN RAISE EXCEPTION 'Datos de cliente inválidos.' USING ERRCODE='22023'; END IF;
  FOR k IN SELECT unnest(ARRAY['2','3','8']) LOOP
   x:=(a->>('price'||k))::numeric;
   IF x IS NULL OR NOT(x BETWEEN 0 AND 9007199254740991) OR x<>trunc(x) THEN RAISE EXCEPTION 'Precio inválido.' USING ERRCODE='22023'; END IF;
  END LOOP;
  item:=jsonb_build_object('name',regexp_replace(a->>'name','^\s+|\s+$','','g'),'phone',coalesce(a->>'phone',''),'address',coalesce(a->>'address',''),'type',mode,'prices',jsonb_build_object('2',(a->>'price2')::numeric,'3',(a->>'price3')::numeric,'8',(a->>'price8')::numeric));
  SELECT (ord-1)::integer,value INTO i,c FROM jsonb_array_elements(o->'clients') WITH ORDINALITY z(value,ord) WHERE value->>'id'=cid;
  IF a->>'operation'='client' AND i IS NULL THEN
   e:=jsonb_set(e,'{clients}',(e->'clients')||jsonb_build_array(item||jsonb_build_object('id',cid,'stock',jsonb_build_object('2',0,'3',0,'8',0),'debt',0)));
  ELSIF a->>'operation'='editClient' AND i IS NOT NULL THEN
   e:=jsonb_set(e,ARRAY['clients',i::text],c||item);
  ELSE RAISE EXCEPTION 'Alta o edición inválida.' USING ERRCODE='22023'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(e->'clients') z WHERE z->>'id'<>cid AND lower(z->>'name')=lower(item->>'name')) THEN RAISE EXCEPTION 'Ya existe un cliente con ese nombre.' USING ERRCODE='22023'; END IF;
  em:=em||jsonb_build_object('clientId',cid);
 ELSIF t IN ('production','transfer','adjust') THEN
  q:=(a->>'qty')::numeric;
  IF sku IS NULL OR sku NOT IN ('2','3','8') OR q IS NULL OR NOT(q BETWEEN 1 AND 9007199254740991) OR q<>trunc(q) THEN RAISE EXCEPTION 'Cantidad o presentación inválida.' USING ERRCODE='22023'; END IF;
  IF t='production' THEN
   path:=ARRAY['stock','factory',sku];e:=jsonb_set(e,path,to_jsonb((e#>>path)::numeric+q));
  ELSIF t='transfer' THEN
   path:=ARRAY['stock','factory',sku];e:=jsonb_set(e,path,to_jsonb((e#>>path)::numeric-q));
   path:=ARRAY['stock','depot',sku];e:=jsonb_set(e,path,to_jsonb((e#>>path)::numeric+q));
  ELSE
   loc:=a->>'location';
   IF loc IS NULL OR loc NOT IN ('factory','depot') OR coalesce(a->>'direction','') NOT IN ('add','subtract') OR coalesce(btrim(a->>'reason'),'')='' THEN RAISE EXCEPTION 'Ajuste inválido.' USING ERRCODE='22023'; END IF;
   IF a->>'direction'='subtract' THEN q:=-q; END IF;
   path:=ARRAY['stock',loc,sku];e:=jsonb_set(e,path,to_jsonb((e#>>path)::numeric+q));
  END IF;
  em:=em||jsonb_build_object('sku',sku,'qty',q);
 ELSIF t IN ('direct','consignment','collect','undo') THEN
  IF t='undo' THEN
   orig:=o->'movements'->0;cid:=orig->>'clientId';sku:=orig->>'sku';
   IF coalesce(orig->>'type','') NOT IN ('direct','consignment','collect') OR orig->>'id' IS DISTINCT FROM a->>'originalId' OR coalesce(btrim(a->>'reason'),'')='' THEN RAISE EXCEPTION 'Solo se puede anular la última operación comercial.' USING ERRCODE='22023'; END IF;
   paid:=coalesce((orig->>'paid')::numeric,0);amt:=coalesce((orig->>'amount')::numeric,0);
   IF orig->>'type'='direct' THEN ds:=(orig->>'sold')::numeric;
   ELSIF orig->>'type'='consignment' THEN ds:=(orig->>'delivered')::numeric-(orig->>'returned')::numeric;cs:=(orig->>'sold')::numeric-ds; END IF;
   dd:=paid-amt;cash:=-paid;em:=em||jsonb_build_object('originalId',orig->>'id');
  ELSE
   cid:=a->>'clientId';paid:=coalesce(nullif(a->>'paid','')::numeric,0);
   IF NOT(paid BETWEEN 0 AND 9007199254740991) OR paid<>trunc(paid) THEN RAISE EXCEPTION 'Cobro inválido.' USING ERRCODE='22023'; END IF;
  END IF;
  SELECT (ord-1)::integer,value INTO i,c FROM jsonb_array_elements(o->'clients') WITH ORDINALITY z(value,ord) WHERE value->>'id'=cid;
  IF i IS NULL THEN RAISE EXCEPTION 'Cliente no encontrado.' USING ERRCODE='22023'; END IF;
  em:=em||jsonb_build_object('clientId',cid);
  IF t IN ('direct','consignment') THEN
   IF sku IS NULL OR sku NOT IN ('2','3','8') THEN RAISE EXCEPTION 'Presentación inválida.' USING ERRCODE='22023'; END IF;
   IF t='direct' THEN sold:=(a->>'qty')::numeric;
   ELSE sold:=coalesce(nullif(a->>'sold','')::numeric,0);delivered:=coalesce(nullif(a->>'delivered','')::numeric,0);returned:=coalesce(nullif(a->>'returned','')::numeric,0); END IF;
   FOREACH x IN ARRAY ARRAY[sold,delivered,returned] LOOP
    IF x IS NULL OR NOT(x BETWEEN 0 AND 9007199254740991) OR x<>trunc(x) THEN RAISE EXCEPTION 'Cantidad inválida.' USING ERRCODE='22023'; END IF;
   END LOOP;
   IF (t='direct' AND sold=0) OR (t='consignment' AND sold+delivered+returned+paid=0) THEN RAISE EXCEPTION 'Operación sin cantidades.' USING ERRCODE='22023'; END IF;
   price:=(c->'prices'->>sku)::numeric;
   IF price IS NULL OR price<0 OR (sold>0 AND price<=0) THEN RAISE EXCEPTION 'Configurá un precio mayor a cero para esta presentación.' USING ERRCODE='22023'; END IF;
   amt:=sold*price;em:=em||jsonb_build_object('sku',sku,'sold',sold,'paid',paid,'amount',amt);
   IF t='direct' THEN ds:=-sold;
   ELSE
    IF delivered>(o->'stock'->'depot'->>sku)::numeric THEN RAISE EXCEPTION 'Entrega inválida.' USING ERRCODE='22023'; END IF;
    ds:=returned-delivered;cs:=delivered-sold-returned;em:=em||jsonb_build_object('delivered',delivered,'returned',returned);
   END IF;
   dd:=amt-paid;cash:=paid;
  ELSIF t='collect' THEN
   IF paid<=0 THEN RAISE EXCEPTION 'Cobro inválido.' USING ERRCODE='22023'; END IF;
   dd:=-paid;cash:=paid;em:=em||jsonb_build_object('paid',paid,'amount',0);
  END IF;
  IF sku IS NOT NULL AND sku IN ('2','3','8') THEN
   path:=ARRAY['stock','depot',sku];e:=jsonb_set(e,path,to_jsonb((e#>>path)::numeric+ds));
   path:=ARRAY['clients',i::text,'stock',sku];e:=jsonb_set(e,path,to_jsonb((e#>>path)::numeric+cs));
  END IF;
  path:=ARRAY['clients',i::text,'debt'];e:=jsonb_set(e,path,to_jsonb((e#>>path)::numeric+dd));
  e:=jsonb_set(e,'{cash}',to_jsonb((e->>'cash')::numeric+cash));
 ELSIF t IN ('expense','income','purchase','pay') THEN
  q:=(a->>'amount')::numeric;
  IF q IS NULL OR NOT(q BETWEEN 1 AND 9007199254740991) OR q<>trunc(q) THEN RAISE EXCEPTION 'Importe inválido.' USING ERRCODE='22023'; END IF;
  IF t<>'pay' AND coalesce(btrim(a->>'title'),'')='' THEN RAISE EXCEPTION 'Indicá un concepto.' USING ERRCODE='22023'; END IF;
  em:=em||jsonb_build_object('amount',0,'paid',0);
  IF t='expense' THEN em:=em||jsonb_build_object('cost',q);cash:=-q;
  ELSIF t='income' THEN em:=em||jsonb_build_object('inflow',q);cash:=q;
  ELSIF t='purchase' THEN
   paid:=(a->>'paid')::numeric;j:=jsonb_array_length(o->'purchases');p:=n->'purchases'->j;
   IF paid IS NULL OR NOT(paid BETWEEN 0 AND q) OR paid<>trunc(paid) OR coalesce(p->>'id','')='' OR EXISTS(SELECT 1 FROM jsonb_array_elements(o->'purchases') z WHERE z->>'id'=p->>'id') THEN RAISE EXCEPTION 'Compra inválida.' USING ERRCODE='22023'; END IF;
   e:=jsonb_set(e,'{purchases}',(e->'purchases')||jsonb_build_array(jsonb_build_object('id',p->>'id','title',a->>'title','amount',q,'paid',paid)));cash:=-paid;em:=em||jsonb_build_object('cost',q);
  ELSE
   SELECT (ord-1)::integer,value INTO j,p FROM jsonb_array_elements(o->'purchases') WITH ORDINALITY z(value,ord) WHERE value->>'id'=a->>'purchaseId';
   IF j IS NULL OR q+(p->>'paid')::numeric>(p->>'amount')::numeric THEN RAISE EXCEPTION 'Pago inválido.' USING ERRCODE='22023'; END IF;
   path:=ARRAY['purchases',j::text,'paid'];e:=jsonb_set(e,path,to_jsonb((p->>'paid')::numeric+q));cash:=-q;
  END IF;
  e:=jsonb_set(e,'{cash}',to_jsonb((e->>'cash')::numeric+cash));
 ELSE RAISE EXCEPTION 'Operación desconocida.' USING ERRCODE='22023'; END IF;
 IF (m-ARRAY['id','at','desc']) IS DISTINCT FROM em OR coalesce(m->>'desc','')='' OR coalesce(m->>'at','')='' THEN RAISE EXCEPTION 'El movimiento no coincide con la operación.' USING ERRCODE='22023'; END IF;
 IF e IS NULL OR (e-'movements') IS DISTINCT FROM (n-'movements') THEN RAISE EXCEPTION 'La operación no coincide con el stock, deuda o caja.' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each_text(e->'stock'->'factory') z WHERE z.value::numeric<0) OR EXISTS(SELECT 1 FROM jsonb_each_text(e->'stock'->'depot') z WHERE z.value::numeric<0) OR EXISTS(SELECT 1 FROM jsonb_array_elements(e->'clients') z WHERE (z->>'debt')::numeric<0 OR EXISTS(SELECT 1 FROM jsonb_each_text(z->'stock') v WHERE v.value::numeric<0)) THEN RAISE EXCEPTION 'El stock o la deuda no pueden ser negativos.' USING ERRCODE='22023'; END IF;
END;
$validator$;
REVOKE ALL ON FUNCTION public.felifrio_v2_validate_transition(jsonb,jsonb,jsonb) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.felifrio_v2_commit(p_operation_id uuid, p_revision bigint, p_action jsonb, p_next_state jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=(select auth.uid());v_old jsonb;v_rev bigint;v_receipt jsonb;v_new_rev bigint;
begin
 if v_user is null or not exists(select 1 from public.felifrio_approved_users a where a.user_id=v_user) then raise exception 'Cuenta no autorizada.' using errcode='28000';end if;
 if p_operation_id is null or p_revision is null or p_revision<0 or
    jsonb_typeof(p_action)<>'object' or jsonb_typeof(p_next_state)<>'object' or
    p_next_state->>'version'<>'2' or jsonb_typeof(p_next_state->'clients')<>'array' or
    jsonb_typeof(p_next_state->'movements')<>'array' or jsonb_typeof(p_next_state->'stock')<>'object' then
  raise exception 'Datos de operación inválidos.' using errcode='22023';end if;
 select state,revision into v_old,v_rev from public.felifrio_v2_state where user_id=v_user for update;
 if not found then raise exception 'Actualizá la página para preparar los datos.' using errcode='40001';end if;
 select request into v_receipt from public.felifrio_v2_receipts where user_id=v_user and operation_id=p_operation_id;
 if found then
  if v_receipt<>p_action then raise exception 'Movimiento duplicado con otros valores.' using errcode='23505';end if;
  return jsonb_build_object('state',v_old,'revision',v_rev,'replayed',true);
 end if;
 if p_revision<>v_rev then raise exception 'Otra pantalla guardó cambios. Actualizá los datos antes de continuar.' using errcode='40001';end if;
 if jsonb_array_length(p_next_state->'movements')<>jsonb_array_length(v_old->'movements')+1 or
    p_next_state->'movements'->0->>'id' is distinct from p_operation_id::text or
    p_next_state->'movements'->0->>'type' is distinct from p_action->>'type' or
    (p_next_state->'movements')-0<>v_old->'movements' or
    p_next_state->'legacy' is distinct from v_old->'legacy' then
  raise exception 'El historial no coincide con la operación.' using errcode='22023';end if;
 if exists(select 1 from jsonb_each_text(p_next_state->'stock'->'factory') t where t.value::numeric<0)
    or exists(select 1 from jsonb_each_text(p_next_state->'stock'->'depot') t where t.value::numeric<0)
    or exists(select 1 from jsonb_array_elements(p_next_state->'clients') c,jsonb_each_text(c->'stock') t where t.value::numeric<0)
    or exists(select 1 from jsonb_array_elements(p_next_state->'clients') c where (c->>'debt')::numeric<0) then
   raise exception 'El stock o la deuda no pueden ser negativos.' using errcode='22023';end if;
 perform public.felifrio_v2_validate_transition(v_old,p_action,p_next_state);
 v_new_rev:=v_rev+1;
 update public.felifrio_v2_state set state=p_next_state,revision=v_new_rev,updated_at=now() where user_id=v_user;
 insert into public.felifrio_v2_receipts(user_id,operation_id,request,revision) values(v_user,p_operation_id,p_action,v_new_rev);
 return jsonb_build_object('state',p_next_state,'revision',v_new_rev,'replayed',false);
end;
$function$;
