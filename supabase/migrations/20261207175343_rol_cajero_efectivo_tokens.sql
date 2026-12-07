-- Cajero: only Efectivo/Tokens routes; supporting rows keep cash and client balances complete.
ALTER TABLE public.profiles DROP CONSTRAINT profiles_role_check;
ALTER TABLE public.profiles ADD CONSTRAINT profiles_role_check CHECK (role IN ('super_admin','administrador','supervisor','comercial','operador','dispersor','auditor','contador','cajero','client','cliente'));
CREATE OR REPLACE FUNCTION kaupaloki_private.es_caja(p_id text, p_nombre text DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$
 SELECT EXISTS (SELECT 1 FROM public.activos_liquidos a WHERE upper(btrim(a.activo))='EFECTIVO-CAJA' AND coalesce(a.divisa,'COP')='COP' AND (a.id::text=nullif(p_id,'') OR (nullif(p_id,'') IS NULL AND upper(btrim(p_nombre))=upper(btrim(a.activo)))))
$$;
REVOKE ALL ON FUNCTION kaupaloki_private.es_caja(text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION kaupaloki_private.es_caja(text,text) TO authenticated;
CREATE OR REPLACE FUNCTION kaupaloki_private.staff_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT CASE
    WHEN lower(trim(p.role::text)) IN ('dispersador', 'dispersor') THEN 'dispersor'
    WHEN lower(trim(p.role::text)) IN ('super_admin', 'superadmin') THEN 'super_admin'
    WHEN lower(trim(p.role::text)) IN ('admin', 'administrador') THEN 'administrador'
    WHEN lower(trim(p.role::text)) IN ('supervisora', 'supervisor') THEN 'supervisor'
    ELSE lower(trim(p.role::text))
  END
  FROM public.profiles p
  WHERE p.id = (SELECT auth.uid())
    AND lower(trim(p.role::text)) IN ('administrador','admin','super_admin','superadmin','supervisor','supervisora','comercial','operador','dispersor','dispersador','auditor','contador','cajero')
    AND coalesce(lower(trim(p.status::text)),'') NOT IN ('inactivo','inactive')
  LIMIT 1;
$function$
;
CREATE OR REPLACE FUNCTION public.actualizar_perfil_dashboard(p_id uuid, p_changes jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor text := kaupaloki_private.staff_role();
  changes public.profiles%rowtype;
  new_email text;
begin
  if coalesce(actor,'') not in ('administrador','super_admin') then raise insufficient_privilege; end if;
  changes := jsonb_populate_record(null::public.profiles, p_changes);

  if changes.role is not null and changes.role not in ('administrador','super_admin','supervisor','comercial','operador','dispersor','auditor','contador','cajero') then
    raise invalid_parameter_value;
  end if;
  if changes.status is not null and lower(changes.status) not in ('activo','invitado','inactivo') then raise invalid_parameter_value; end if;
  if actor <> 'super_admin' and changes.role = 'super_admin' then raise insufficient_privilege; end if;

  -- Handle email update if provided
  if p_changes ? 'email' then
    new_email := lower(trim(p_changes->>'email'));
    if new_email is not null and new_email <> '' then
      if exists (select 1 from auth.users where lower(email) = new_email and id <> p_id) then
        raise exception 'El correo % ya se encuentra registrado.', new_email;
      end if;

      update auth.users
      set email = new_email,
          raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) || jsonb_build_object('email', new_email),
          updated_at = now()
      where id = p_id;
    end if;
  end if;

  update public.profiles
  set email = coalesce(new_email, email),
      full_name = coalesce(changes.full_name, full_name),
      pais = coalesce(changes.pais, pais),
      role = coalesce(changes.role, role),
      status = coalesce(lower(changes.status), status),
      authorized_currencies = coalesce(changes.authorized_currencies, authorized_currencies)
  where id = p_id and (actor = 'super_admin' or (role <> 'super_admin' and not coalesce(is_super_admin, false)));

  -- Keep auth.users metadata in sync with profile updates
  update auth.users
  set raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb)
      || jsonb_build_object(
           'role', (select role from public.profiles where id = p_id),
           'full_name', (select full_name from public.profiles where id = p_id),
           'authorized_currencies', (select authorized_currencies from public.profiles where id = p_id),
           'pais', (select pais from public.profiles where id = p_id)
         ),
      updated_at = now()
  where id = p_id;

  return found;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.trg_profiles_auto_fill()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_role_prefix TEXT;
  v_clean_name TEXT;
  v_country TEXT;
  v_max_num INTEGER;
  v_num INTEGER;
BEGIN
  IF (NEW.role='cajero' AND coalesce(NEW.operator_code,'') !~ '^UCJ[0-9]{3}-') OR NEW.operator_code IS NULL OR NEW.operator_code = '' OR NEW.operator_code = 'AUTO'
    OR (TG_OP='UPDATE' AND NEW.role IN ('contador','cajero') AND OLD.role IS DISTINCT FROM NEW.role) THEN
    IF NEW.role = 'super_admin' THEN
      v_role_prefix := 'SA';
    ELSIF NEW.role = 'administrador' OR NEW.role = 'admin' THEN
      v_role_prefix := 'AD';
    ELSIF NEW.role = 'dispersor' OR NEW.role = 'dispersador' THEN
      v_role_prefix := 'DS';
    ELSIF NEW.role = 'comercial' THEN
      v_role_prefix := 'CO';
    ELSIF NEW.role = 'supervisor' THEN
      v_role_prefix := 'SU';
    ELSIF NEW.role = 'cajero' THEN
      v_role_prefix := 'CJ';
    ELSIF NEW.role = 'contador' THEN
      v_role_prefix := 'CT';
    ELSIF NEW.role = 'auditor' THEN
      v_role_prefix := 'AU';
    ELSIF NEW.role = 'cliente' OR NEW.role = 'client' THEN
      v_role_prefix := 'CL';
    ELSE
      v_role_prefix := 'OP';
    END IF;

    PERFORM pg_advisory_xact_lock(814636, 3);

    SELECT COALESCE(MAX(
      NULLIF(SUBSTRING(operator_code FROM 4 FOR 3), '')::INTEGER
    ), 0) INTO v_max_num
    FROM public.profiles
    WHERE operator_code ~ '^U[A-Z]{2}[0-9]{3}-';

    v_num := v_max_num + 1;

    v_clean_name := UPPER(REGEXP_REPLACE(SPLIT_PART(TRIM(COALESCE(NEW.full_name, 'USR')), ' ', 1), '[^a-zA-Z0-9]+', '', 'g'));
    IF v_clean_name = '' THEN
      v_clean_name := 'USR';
    END IF;

    v_country := UPPER(SUBSTRING(REGEXP_REPLACE(COALESCE(NEW.pais, 'COL'), '[^a-zA-Z0-9]+', '', 'g'), 1, 3));
    IF v_country = '' THEN
      v_country := 'COL';
    END IF;

    NEW.operator_code := 'U' || v_role_prefix || LPAD(v_num::TEXT, 3, '0') || '-' || v_clean_name || '-' || v_country;
  END IF;

  RETURN NEW;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.emitir_token_pago_efectivo(p_pago_id uuid)
 RETURNS cash_tokens
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  pago public.efectivo;
  token public.cash_tokens;
begin
  if coalesce(kaupaloki_private.staff_role(), '') not in ('administrador', 'super_admin', 'cajero') then
    raise exception 'Solo administración puede emitir un token de pago.' using errcode = '42501';
  end if;

  select * into strict pago from public.efectivo where id = p_pago_id for update;
  if upper(btrim(pago.tipo)) not in ('PAGO', 'EGRESO') or pago.monto <= pago.comision_cop then
    raise exception 'Selecciona un pago con efectivo por entregar.';
  end if;

  update public.cash_tokens set estado = 'expirado'
  where efectivo_id = pago.id and estado = 'activo' and expires_at <= clock_timestamp();

  select * into token from public.cash_tokens
  where efectivo_id = pago.id and estado in ('activo', 'entregado') for update;
  if found then
    return token;
  end if;

  insert into public.cash_tokens (efectivo_id)
  values (pago.id)
  returning * into token;
  return token;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.entregar_token_efectivo(p_token_id uuid, p_updated_at timestamp with time zone)
 RETURNS cash_tokens
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE token public.cash_tokens; actor_name text;
BEGIN
  IF auth.uid() IS NULL OR coalesce(kaupaloki_private.staff_role(),'') NOT IN ('administrador','super_admin','cajero','supervisor') THEN
    RAISE EXCEPTION 'Tu perfil no puede confirmar entregas de efectivo.' USING ERRCODE='42501';
  END IF;
  SELECT * INTO token FROM public.cash_tokens WHERE id=p_token_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'El token ya no está disponible.' USING ERRCODE='P0002'; END IF;
  IF token.estado='entregado' THEN RAISE EXCEPTION 'Este token ya fue entregado. No se puede volver a entregar.' USING ERRCODE='22023'; END IF;
  IF token.estado<>'activo' OR token.expires_at<=clock_timestamp() THEN
    RAISE EXCEPTION 'Este token ya no está vigente para entrega.' USING ERRCODE='22023';
  END IF;
  IF token.updated_at IS DISTINCT FROM p_updated_at THEN
    RAISE EXCEPTION 'El token cambió. Vuelve a escanearlo antes de confirmar la entrega.' USING ERRCODE='40001';
  END IF;
  SELECT coalesce(nullif(btrim(full_name),''),id::text) INTO actor_name FROM public.profiles WHERE id=auth.uid();
  UPDATE public.cash_tokens SET estado='entregado',status='entregado',redeemed_at=clock_timestamp(),
    redeemed_by=auth.uid(),redeemed_by_name=actor_name
  WHERE id=token.id RETURNING * INTO token;
  RETURN token;
END;
$function$
;
CREATE OR REPLACE FUNCTION kaupaloki_private.validar_token_pago()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  pago public.efectivo;
  reopening boolean := false;
  actor_name text;
  reason text;
  expected_history jsonb;
BEGIN
  IF tg_op='DELETE' THEN
    IF old.efectivo_id IS NOT NULL THEN
      RAISE EXCEPTION 'Cancela el token desde el listado para conservar el historial del pago.';
    END IF;
    RETURN old;
  END IF;
  IF tg_op='INSERT' AND new.reopen_history<>'[]'::jsonb THEN
    RAISE EXCEPTION 'El historial de correcciones no puede modificarse.' USING ERRCODE='42501';
  END IF;
  IF tg_op='UPDATE' THEN
    reopening := old.estado='entregado' AND new.estado='activo';
    IF reopening THEN
      IF coalesce(kaupaloki_private.staff_role(),'')<>'super_admin' OR EXISTS (
        SELECT 1 FROM public.profiles WHERE id=auth.uid()
          AND lower(btrim(coalesce(status,''))) IN ('inactivo','inactive','invitado','invited')
      ) THEN RAISE EXCEPTION 'Solo Super Admin puede devolver un token a pendiente.' USING ERRCODE='42501'; END IF;
      SELECT coalesce(nullif(btrim(full_name),''),id::text) INTO actor_name FROM public.profiles WHERE id=auth.uid();
      reason := btrim(new.reopen_history->-1->>'reason');
      expected_history := old.reopen_history || jsonb_build_array(jsonb_build_object(
        'reopened_at',now(),'reopened_by',auth.uid(),'reopened_by_name',actor_name,'reason',reason,
        'previous_redeemed_at',old.redeemed_at,'previous_redeemed_by',old.redeemed_by,
        'previous_redeemed_by_name',old.redeemed_by_name,'previous_expires_at',old.expires_at
      ));
      IF reason IS NULL OR length(reason)<3 OR length(reason)>500
        OR new.reopen_history IS DISTINCT FROM expected_history
        OR new.redeemed_at IS NOT NULL OR new.redeemed_by IS NOT NULL OR new.redeemed_by_name IS NOT NULL
        OR new.expires_at IS DISTINCT FROM now()+interval '2 months'
        OR old.efectivo_id IS NULL OR new.efectivo_id IS DISTINCT FROM old.efectivo_id
      THEN RAISE EXCEPTION 'La corrección requiere un motivo e historial válidos.' USING ERRCODE='22023'; END IF;
    ELSIF new.reopen_history IS DISTINCT FROM old.reopen_history THEN
      RAISE EXCEPTION 'El historial de correcciones no puede modificarse.' USING ERRCODE='42501';
    END IF;
    IF old.estado='entregado' AND NOT reopening AND
      (new.redeemed_at,new.redeemed_by,new.redeemed_by_name) IS DISTINCT FROM
      (old.redeemed_at,old.redeemed_by,old.redeemed_by_name)
    THEN RAISE EXCEPTION 'Usa la corrección de entrega para cambiar un token entregado.' USING ERRCODE='42501'; END IF;
  END IF;

  IF tg_op='UPDATE' AND old.efectivo_id IS NOT NULL THEN
    IF new.efectivo_id IS DISTINCT FROM old.efectivo_id THEN
      IF new.efectivo_id IS NOT NULL OR pg_trigger_depth()<2 OR EXISTS (SELECT 1 FROM public.efectivo WHERE id=old.efectivo_id) THEN
        RAISE EXCEPTION 'El vínculo del token con el pago no puede cambiar.';
      END IF;
      new.pago_codigo := old.pago_codigo;
      IF old.estado='activo' THEN
        new.estado := 'cancelado'; new.status := 'cancelado';
        new.cancelled_at := now(); new.cancel_reason := 'Pago anulado';
      END IF;
      RETURN new;
    END IF;
    IF new.estado IS DISTINCT FROM old.estado AND NOT reopening AND (
      old.estado<>'activo' OR (new.estado='entregado' AND old.expires_at<=clock_timestamp())
    ) THEN RAISE EXCEPTION 'Este token ya no está disponible para entrega.'; END IF;
  ELSIF new.efectivo_id IS NOT NULL AND (
    tg_op<>'INSERT' OR coalesce(kaupaloki_private.staff_role(),'') NOT IN ('administrador','super_admin','cajero')
  ) THEN RAISE EXCEPTION 'Solo administración puede vincular un token a un pago.' USING ERRCODE='42501'; END IF;
  IF new.efectivo_id IS NULL THEN
    new.pago_codigo := CASE WHEN tg_op='UPDATE' THEN old.pago_codigo ELSE NULL END;
    RETURN new;
  END IF;
  SELECT * INTO STRICT pago FROM public.efectivo WHERE id=new.efectivo_id;
  IF upper(btrim(pago.tipo)) NOT IN ('PAGO','EGRESO') THEN RAISE EXCEPTION 'El token debe vincularse a una salida de efectivo.'; END IF;
  IF tg_op='INSERT' THEN
    new.monto := pago.monto-pago.comision_cop; new.divisa := 'COP';
    IF new.monto IS NULL OR new.monto<=0 THEN RAISE EXCEPTION 'El pago debe tener efectivo por entregar.'; END IF;
  ELSIF new.monto IS DISTINCT FROM old.monto OR new.divisa IS DISTINCT FROM old.divisa
    OR new.token_code IS DISTINCT FROM old.token_code OR (new.expires_at IS DISTINCT FROM old.expires_at AND NOT reopening)
  THEN RAISE EXCEPTION 'Emite un reemplazo para cambiar el vale de un pago.'; END IF;
  new.referencia := pago.referencia; new.pago_codigo := pago.codigo;
  RETURN new;
END;
$function$
;
CREATE OR REPLACE FUNCTION kaupaloki_private.movimientos_tesoreria()
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL OR coalesce(kaupaloki_private.staff_role(),'') NOT IN ('administrador','super_admin','supervisor','auditor','cajero') OR EXISTS(
 SELECT 1 FROM public.profiles WHERE id=auth.uid() AND lower(coalesce(status,'')) IN ('inactivo','inactive','invitado','invited')
 ) THEN RAISE insufficient_privilege; END IF;
 RETURN QUERY SELECT jsonb_build_object(
 'id',m.id,'codigo',m.codigo,'socio_id',m.socio_id,'socio_nombre',p.nombre,'fecha',m.fecha,
 'tipo',m.tipo,'monto',m.monto,'monto_cop',m.monto_cop,'tasa',m.tasa,'medio',m.medio,
 'cuenta_liquida_id',m.cuenta_liquida_id,'cuenta_digital_id',m.cuenta_digital_id,
 'created_by',m.created_by,'created_by_name',m.created_by_name,'created_at_audit',m.created_at_audit,
 'created_at',m.created_at,'numero',m.numero)
 FROM public.capital_movimientos m LEFT JOIN public.capital_socios p ON p.id=m.socio_id
 WHERE (m.cuenta_liquida_id IS NOT NULL OR m.cuenta_digital_id IS NOT NULL)
 AND (kaupaloki_private.staff_role()<>'cajero' OR kaupaloki_private.es_caja(m.cuenta_liquida_id::text))
 ORDER BY m.fecha DESC,m.created_at_audit DESC NULLS LAST,m.created_at DESC NULLS LAST,m.numero DESC NULLS LAST,m.id;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.registrar_pago_con_token(p_pago jsonb)
 RETURNS cash_tokens
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  pago public.efectivo := jsonb_populate_record(null::public.efectivo, p_pago);
begin
  if coalesce(kaupaloki_private.staff_role(), '') not in ('administrador', 'super_admin', 'cajero') then
    raise exception 'Solo administración puede registrar un pago con token.' using errcode = '42501';
  end if;
  if pago.id is null or pago.monto is null or pago.comision_cop is null or pago.monto <= pago.comision_cop
     or nullif(btrim(pago.referencia), '') is null then
    raise exception 'El monto y la referencia del pago son obligatorios.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(pago.id::text, 0));
  if not exists (select 1 from public.efectivo where id = pago.id) then
    insert into public.efectivo (
      id, codigo, fecha, tipo, cliente_id, cliente_codigo, cliente_nombre, monto,
      comision_cop, origen_fondos, origen_fondos_id, referencia
    ) values (
      pago.id, pago.codigo, pago.fecha, 'PAGO', pago.cliente_id, pago.cliente_codigo,
      pago.cliente_nombre, pago.monto, pago.comision_cop, pago.origen_fondos, pago.origen_fondos_id, pago.referencia
    );
  end if;
  return public.emitir_token_pago_efectivo(pago.id);
end;
$function$
;
ALTER POLICY "portal_staff_read_only" ON public.clientes USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) IS NOT NULL) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
ALTER POLICY "roles_read_scope" ON public.clientes USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'comercial'::text, 'operador'::text, 'dispersor'::text, 'auditor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
CREATE POLICY cajero_consulta ON public.clientes FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (true));
ALTER POLICY "negocios_divisa_select" ON public.negocios USING (((kaupaloki_private.puede_operar_divisa((divisa_codigo)::text) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
ALTER POLICY "portal_staff_read_only" ON public.negocios USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) IS NOT NULL) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
ALTER POLICY "roles_read_scope" ON public.negocios USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'comercial'::text, 'operador'::text, 'auditor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
CREATE POLICY cajero_consulta ON public.negocios FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (true));
ALTER POLICY "dispersiones_currency_read" ON public.dispersiones USING ((kaupaloki_private.puede_operar_divisa('COP'::text)) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
ALTER POLICY "portal_staff_read_only" ON public.dispersiones USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) IS NOT NULL) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
ALTER POLICY "roles_read_scope" ON public.dispersiones USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'dispersor'::text, 'operador'::text, 'auditor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
CREATE POLICY cajero_consulta ON public.dispersiones FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (true));
ALTER POLICY "portal_staff_read_only" ON public.efectivo USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) IS NOT NULL) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
ALTER POLICY "roles_read_scope" ON public.efectivo USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
CREATE POLICY cajero_consulta ON public.efectivo FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (true));
ALTER POLICY "dashboard_staff_only" ON public.activos_liquidos USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
ALTER POLICY "roles_read_scope" ON public.activos_liquidos USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
CREATE POLICY cajero_consulta ON public.activos_liquidos FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (true));
ALTER POLICY "dashboard_staff_only" ON public.activos_digitales USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
ALTER POLICY "roles_read_scope" ON public.activos_digitales USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
CREATE POLICY cajero_consulta ON public.activos_digitales FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (true));
ALTER POLICY "roles_read_scope" ON public.instituciones USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'comercial'::text, 'operador'::text, 'dispersor'::text, 'auditor'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
CREATE POLICY cajero_consulta ON public.instituciones FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (true));
ALTER POLICY "dashboard_staff_only" ON public.divisas USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) IS NOT NULL) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
ALTER POLICY "roles_read_scope" ON public.divisas USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'comercial'::text, 'operador'::text, 'dispersor'::text, 'auditor'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
CREATE POLICY cajero_consulta ON public.divisas FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (true));
ALTER POLICY "dashboard_staff_only" ON public.gastos USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
ALTER POLICY "roles_read_scope" ON public.gastos USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
CREATE POLICY cajero_consulta ON public.gastos FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)));
ALTER POLICY "dashboard_staff_only" ON public.ventas_usdt USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(destino_fondos_id::text,destino_fondos_nombre))));
ALTER POLICY "roles_read_scope" ON public.ventas_usdt USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(destino_fondos_id::text,destino_fondos_nombre))));
CREATE POLICY cajero_consulta ON public.ventas_usdt FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(destino_fondos_id::text,destino_fondos_nombre)));
ALTER POLICY "roles_read_scope" ON public.transferencias_internas USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (((tipo_origen='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(origen_id::text,origen_nombre)) OR (tipo_destino='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(destino_id::text,destino_nombre))))));
CREATE POLICY cajero_consulta ON public.transferencias_internas FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND (((tipo_origen='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(origen_id::text,origen_nombre)) OR (tipo_destino='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(destino_id::text,destino_nombre)))));
ALTER POLICY "roles_read_scope" ON public.cash_tokens USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND ((efectivo_id IS NOT NULL OR pago_codigo IS NOT NULL))));
CREATE POLICY cajero_consulta ON public.cash_tokens FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero' AND ((efectivo_id IS NOT NULL OR pago_codigo IS NOT NULL)));
ALTER POLICY "roles_write_insert" ON public.efectivo  WITH CHECK (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'operador'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
CREATE POLICY cajero_insert ON public.efectivo FOR INSERT TO authenticated  WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
ALTER POLICY "roles_write_update" ON public.efectivo USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'operador'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) WITH CHECK (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'operador'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
CREATE POLICY cajero_update ON public.efectivo FOR UPDATE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
ALTER POLICY "roles_write_delete" ON public.efectivo USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) ;
CREATE POLICY cajero_delete ON public.efectivo FOR DELETE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) ;
ALTER POLICY "roles_write_insert" ON public.gastos  WITH CHECK ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text])) OR ((( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text) AND (monto > (0)::numeric) AND (origen_fondos IS DISTINCT FROM 'Capital & Socios'::text) AND (((divisa = 'COP'::text) AND (EXISTS ( SELECT 1
   FROM activos_liquidos a
  WHERE ((a.id)::text = gastos.origen_fondos_id)))) OR ((divisa = 'USDT'::text) AND (EXISTS ( SELECT 1
   FROM activos_digitales a
  WHERE ((a.id)::text = gastos.origen_fondos_id))))) AND ((NULLIF(btrim(comprobante_url), ''::text) IS NULL) OR ((split_part(comprobante_url, '/'::text, 1) = 'storage:gastos'::text) AND (split_part(comprobante_url, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text) AND (EXISTS ( SELECT 1
   FROM storage.objects o
  WHERE ((o.bucket_id = 'comprobantes'::text) AND (o.name = substr(gastos.comprobante_url, 9)) AND (o.owner_id = (( SELECT auth.uid() AS uid))::text))))))))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
CREATE POLICY cajero_insert ON public.gastos FOR INSERT TO authenticated  WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
ALTER POLICY "roles_write_update" ON public.gastos USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) WITH CHECK (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
CREATE POLICY cajero_update ON public.gastos FOR UPDATE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
ALTER POLICY "roles_write_delete" ON public.gastos USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) ;
CREATE POLICY cajero_delete ON public.gastos FOR DELETE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (divisa='COP' AND kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) ;
ALTER POLICY "dispersiones_currency_update" ON public.dispersiones USING ((kaupaloki_private.puede_operar_divisa('COP'::text)) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) WITH CHECK ((kaupaloki_private.puede_operar_divisa('COP'::text)) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
ALTER POLICY "roles_write_update" ON public.dispersiones USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'operador'::text, 'dispersor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) WITH CHECK (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'operador'::text, 'dispersor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
CREATE POLICY cajero_update ON public.dispersiones FOR UPDATE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos))));
ALTER POLICY "roles_write_delete" ON public.dispersiones USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) ;
CREATE POLICY cajero_delete ON public.dispersiones FOR DELETE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(origen_fondos_id::text,origen_fondos)))) ;
ALTER POLICY "roles_write_update" ON public.ventas_usdt USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(destino_fondos_id::text,destino_fondos_nombre)))) WITH CHECK (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(destino_fondos_id::text,destino_fondos_nombre))));
CREATE POLICY cajero_update ON public.ventas_usdt FOR UPDATE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(destino_fondos_id::text,destino_fondos_nombre)))) WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(destino_fondos_id::text,destino_fondos_nombre))));
ALTER POLICY "roles_write_delete" ON public.ventas_usdt USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(destino_fondos_id::text,destino_fondos_nombre)))) ;
CREATE POLICY cajero_delete ON public.ventas_usdt FOR DELETE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (kaupaloki_private.es_caja(destino_fondos_id::text,destino_fondos_nombre)))) ;
ALTER POLICY "roles_write_update" ON public.transferencias_internas USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (((tipo_origen='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(origen_id::text,origen_nombre)) OR (tipo_destino='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(destino_id::text,destino_nombre)))))) WITH CHECK (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (((tipo_origen='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(origen_id::text,origen_nombre)) OR (tipo_destino='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(destino_id::text,destino_nombre))))));
CREATE POLICY cajero_update ON public.transferencias_internas FOR UPDATE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (((tipo_origen='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(origen_id::text,origen_nombre)) OR (tipo_destino='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(destino_id::text,destino_nombre)))))) WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND (((tipo_origen='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(origen_id::text,origen_nombre)) OR (tipo_destino='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(destino_id::text,destino_nombre))))));
ALTER POLICY "roles_write_delete" ON public.transferencias_internas USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (((tipo_origen='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(origen_id::text,origen_nombre)) OR (tipo_destino='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(destino_id::text,destino_nombre)))))) ;
CREATE POLICY cajero_delete ON public.transferencias_internas FOR DELETE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND (((tipo_origen='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(origen_id::text,origen_nombre)) OR (tipo_destino='ACTIVO_LIQUIDO' AND kaupaloki_private.es_caja(destino_id::text,destino_nombre)))))) ;
ALTER POLICY "roles_write_insert" ON public.cash_tokens  WITH CHECK (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (efectivo_id IS NOT NULL)));
CREATE POLICY cajero_insert ON public.cash_tokens FOR INSERT TO authenticated  WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND (efectivo_id IS NOT NULL)));
ALTER POLICY "roles_write_update" ON public.cash_tokens USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND ((efectivo_id IS NOT NULL OR pago_codigo IS NOT NULL)))) WITH CHECK (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND ((efectivo_id IS NOT NULL OR pago_codigo IS NOT NULL))));
CREATE POLICY cajero_update ON public.cash_tokens FOR UPDATE TO authenticated USING (((SELECT kaupaloki_private.staff_role())='cajero' AND ((efectivo_id IS NOT NULL OR pago_codigo IS NOT NULL)))) WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND ((efectivo_id IS NOT NULL OR pago_codigo IS NOT NULL))));
ALTER POLICY "roles_write_insert" ON public.clientes  WITH CHECK (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'operador'::text, 'comercial'::text, 'dispersor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));
CREATE POLICY cajero_insert ON public.clientes FOR INSERT TO authenticated  WITH CHECK (((SELECT kaupaloki_private.staff_role())='cajero' AND (true)));

-- Storage needs an isolated ownership lookup: querying gastos directly in Storage RLS
-- recurses through the existing receipt-existence check on gasto INSERT.
CREATE OR REPLACE FUNCTION kaupaloki_private.puede_ver_comprobante_caja(p_name text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT auth.uid() IS NOT NULL AND kaupaloki_private.staff_role()='cajero' AND (
 split_part(p_name,'/',2)=auth.uid()::text
 OR EXISTS (SELECT 1 FROM public.gastos g WHERE g.divisa='COP' AND kaupaloki_private.es_caja(g.origen_fondos_id::text,g.origen_fondos) AND ('storage:'||p_name)=ANY(string_to_array(g.comprobante_url,',')))
 OR EXISTS (SELECT 1 FROM public.dispersiones d WHERE kaupaloki_private.es_caja(d.origen_fondos_id::text,d.origen_fondos) AND ('storage:'||p_name)=ANY(string_to_array(d.comprobante_url,',')))
 )
$$;
REVOKE ALL ON FUNCTION kaupaloki_private.puede_ver_comprobante_caja(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION kaupaloki_private.puede_ver_comprobante_caja(text) TO authenticated;

ALTER POLICY "comprobantes_only_staff_read" ON storage.objects USING ((((bucket_id <> 'comprobantes'::text) OR ((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text])) OR ((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['operador'::text, 'dispersor'::text])) AND kaupaloki_private.puede_operar_divisa('COP'::text) AND (split_part(name, '/'::text, 1) = 'dispersiones'::text))) OR ((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 1) = 'gastos'::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text)))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (bucket_id='comprobantes' AND kaupaloki_private.puede_ver_comprobante_caja(name)))) ;
ALTER POLICY "comprobantes_only_staff_upload" ON storage.objects  WITH CHECK ((((bucket_id <> 'comprobantes'::text) OR ((split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text) AND (((split_part(name, '/'::text, 1) = ANY (ARRAY['gastos'::text, 'dispersiones'::text])) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((split_part(name, '/'::text, 1) = 'dispersiones'::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['operador'::text, 'dispersor'::text])) AND kaupaloki_private.puede_operar_divisa('COP'::text)))) OR ((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 1) = 'gastos'::text) AND (split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text)))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (bucket_id='comprobantes' AND split_part(name,'/',1) IN ('gastos','dispersiones') AND split_part(name,'/',2)=(SELECT auth.uid())::text)));
ALTER POLICY "comprobantes_staff_read" ON storage.objects USING (((((bucket_id = 'comprobantes'::text) AND ((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text])) OR ((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['operador'::text, 'dispersor'::text])) AND kaupaloki_private.puede_operar_divisa('COP'::text) AND (split_part(name, '/'::text, 1) = 'dispersiones'::text)))) OR ((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 1) = 'gastos'::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text)))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (bucket_id='comprobantes' AND kaupaloki_private.puede_ver_comprobante_caja(name)))) ;
ALTER POLICY "comprobantes_staff_upload" ON storage.objects  WITH CHECK (((((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text) AND (((split_part(name, '/'::text, 1) = ANY (ARRAY['gastos'::text, 'dispersiones'::text])) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((split_part(name, '/'::text, 1) = 'dispersiones'::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['operador'::text, 'dispersor'::text])) AND kaupaloki_private.puede_operar_divisa('COP'::text)))) OR ((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 1) = 'gastos'::text) AND (split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text)))) OR ((SELECT kaupaloki_private.staff_role())='cajero' AND (bucket_id='comprobantes' AND split_part(name,'/',1) IN ('gastos','dispersiones') AND split_part(name,'/',2)=(SELECT auth.uid())::text)));
CREATE OR REPLACE FUNCTION public.guardar_comprobante_dashboard(p_table text, p_id uuid, p_receipt text, p_previous text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  actor text := coalesce(kaupaloki_private.staff_role(), '');
  current_receipt text;
  receipt_parts text[];
  new_receipt text;
  object_path text;
BEGIN
  IF p_table IS NULL OR p_table NOT IN ('gastos', 'dispersiones') THEN RAISE invalid_parameter_value; END IF;
  IF auth.uid() IS NULL OR (
    actor NOT IN ('administrador', 'super_admin', 'supervisor') AND NOT (
      actor='cajero' AND ((p_table='gastos' AND EXISTS (SELECT 1 FROM public.gastos g WHERE g.id=p_id AND g.divisa='COP' AND kaupaloki_private.es_caja(g.origen_fondos_id::text,g.origen_fondos))) OR (p_table='dispersiones' AND EXISTS (SELECT 1 FROM public.dispersiones d WHERE d.id=p_id AND kaupaloki_private.es_caja(d.origen_fondos_id::text,d.origen_fondos))))
    ) AND NOT (
      p_table='dispersiones' AND actor IN ('dispersor', 'operador')
      AND kaupaloki_private.puede_operar_divisa('COP')
    )
  ) THEN RAISE insufficient_privilege; END IF;

  IF p_table='dispersiones' THEN
    SELECT comprobante_url INTO current_receipt FROM public.dispersiones WHERE id=p_id FOR UPDATE;
  ELSE
    SELECT comprobante_url INTO current_receipt FROM public.gastos WHERE id=p_id FOR UPDATE;
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Registro no encontrado' USING ERRCODE='P0002'; END IF;
  IF current_receipt=p_receipt THEN RETURN; END IF;
  IF nullif(btrim(current_receipt), '') IS DISTINCT FROM nullif(btrim(p_previous), '') THEN
    RAISE EXCEPTION 'El comprobante cambió' USING ERRCODE='40001';
  END IF;

  receipt_parts := string_to_array(p_receipt, ',');
  IF coalesce(cardinality(receipt_parts), 0)=0 THEN RAISE invalid_parameter_value; END IF;
  IF cardinality(receipt_parts)>1 AND (
    array_to_string(receipt_parts[1:cardinality(receipt_parts)-1], ',')
      IS DISTINCT FROM current_receipt
  ) THEN RAISE EXCEPTION 'La lista de comprobantes cambió' USING ERRCODE='22023'; END IF;
  new_receipt := btrim(receipt_parts[cardinality(receipt_parts)]);
  object_path := substr(new_receipt, 9);
  IF new_receipt IS NULL OR split_part(new_receipt, '/', 1)<>'storage:' || p_table
    OR split_part(new_receipt, '/', 2)<>auth.uid()::text
    OR NOT EXISTS (
      SELECT 1 FROM storage.objects
      WHERE bucket_id='comprobantes' AND name=object_path AND owner_id::text=auth.uid()::text
    )
  THEN RAISE EXCEPTION 'Archivo no disponible' USING ERRCODE='22023'; END IF;

  IF p_table='dispersiones' THEN
    UPDATE public.dispersiones SET comprobante_url=p_receipt, tiene_comprobante=true WHERE id=p_id;
  ELSE
    UPDATE public.gastos SET comprobante_url=p_receipt WHERE id=p_id;
  END IF;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.marcar_venta_usdt_pendiente(p_venta_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE
  v_row public.ventas_usdt;
BEGIN
  SELECT * INTO v_row FROM public.ventas_usdt WHERE id = p_venta_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venta USDT no encontrada.';
  END IF;

  IF v_row.estado = 'pendiente' THEN
    RETURN jsonb_build_object('success', true, 'already_pending', true, 'codigo', v_row.codigo);
  END IF;

  UPDATE public.ventas_usdt
  SET estado = 'pendiente',
      fecha_recibido = NULL,
      recibido_por = NULL
  WHERE id = p_venta_id;

  RETURN jsonb_build_object('success', true, 'codigo', v_row.codigo);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.marcar_venta_usdt_recibida(p_venta_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE
  v_row public.ventas_usdt;
BEGIN
  SELECT * INTO v_row FROM public.ventas_usdt WHERE id = p_venta_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venta USDT no encontrada.';
  END IF;

  IF v_row.estado = 'recibido' THEN
    RETURN jsonb_build_object('success', true, 'already_received', true, 'codigo', v_row.codigo);
  END IF;

  UPDATE public.ventas_usdt
  SET estado = 'recibido',
      fecha_recibido = clock_timestamp(),
      recibido_por = auth.uid()
  WHERE id = p_venta_id;

  RETURN jsonb_build_object('success', true, 'codigo', v_row.codigo);
END;
$function$
;
 CREATE OR REPLACE FUNCTION public.listar_comisionistas_dashboard()
 RETURNS SETOF comisionistas
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select * from public.comisionistas
  where (select kaupaloki_private.staff_role()) in ('administrador','super_admin','supervisor','auditor','cajero')
  order by fecha_creacion desc nulls last, id;
$function$
;
ALTER POLICY "comisionistas_admin_only_read" ON public.comisionistas USING ((((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text])) OR (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'supervisor'::text))) OR ((SELECT kaupaloki_private.staff_role())='cajero'));
ALTER POLICY "roles_read_scope" ON public.comisionistas USING (((( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text, 'auditor'::text]))) OR ((SELECT kaupaloki_private.staff_role())='cajero'));
CREATE POLICY cajero_consulta ON public.comisionistas FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='cajero');
