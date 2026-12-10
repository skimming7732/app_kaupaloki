-- Capital receipts remain private to the roles that can consult Capital.
ALTER TABLE public.capital_movimientos ADD COLUMN comprobante_url text;

CREATE POLICY capital_auditor_read ON public.capital_movimientos FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='auditor');
CREATE POLICY capital_auditor_read ON public.capital_socios FOR SELECT TO authenticated USING ((SELECT kaupaloki_private.staff_role())='auditor');

CREATE POLICY capital_comprobantes_private ON storage.objects AS RESTRICTIVE FOR SELECT TO authenticated
USING (bucket_id<>'comprobantes' OR split_part(name,'/',1)<>'capital' OR (SELECT kaupaloki_private.staff_role()) IN ('administrador','super_admin','auditor'));
ALTER POLICY "comprobantes_only_staff_upload" ON storage.objects WITH CHECK ((((bucket_id <> 'comprobantes'::text) OR ((split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text) AND (((split_part(name, '/'::text, 1) = ANY (ARRAY['gastos'::text, 'dispersiones'::text])) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((split_part(name, '/'::text, 1) = 'dispersiones'::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['operador'::text, 'dispersor'::text])) AND kaupaloki_private.puede_operar_divisa('COP'::text)))) OR ((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 1) = 'gastos'::text) AND (split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text)) OR ((( SELECT kaupaloki_private.staff_role() AS staff_role) = 'cajero'::text) AND ((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 1) = ANY (ARRAY['gastos'::text, 'dispersiones'::text])) AND (split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text))))) OR (bucket_id='comprobantes' AND split_part(name,'/',1)='capital' AND split_part(name,'/',2)=(SELECT auth.uid())::text AND (SELECT kaupaloki_private.staff_role()) IN ('administrador','super_admin')));
ALTER POLICY "comprobantes_staff_upload" ON storage.objects WITH CHECK (((((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text) AND (((split_part(name, '/'::text, 1) = ANY (ARRAY['gastos'::text, 'dispersiones'::text])) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['administrador'::text, 'super_admin'::text, 'supervisor'::text]))) OR ((split_part(name, '/'::text, 1) = 'dispersiones'::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = ANY (ARRAY['operador'::text, 'dispersor'::text])) AND kaupaloki_private.puede_operar_divisa('COP'::text)))) OR ((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 1) = 'gastos'::text) AND (split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text) AND (( SELECT kaupaloki_private.staff_role() AS staff_role) = 'contador'::text)) OR ((( SELECT kaupaloki_private.staff_role() AS staff_role) = 'cajero'::text) AND ((bucket_id = 'comprobantes'::text) AND (split_part(name, '/'::text, 1) = ANY (ARRAY['gastos'::text, 'dispersiones'::text])) AND (split_part(name, '/'::text, 2) = (( SELECT auth.uid() AS uid))::text))))) OR (bucket_id='comprobantes' AND split_part(name,'/',1)='capital' AND split_part(name,'/',2)=(SELECT auth.uid())::text AND (SELECT kaupaloki_private.staff_role()) IN ('administrador','super_admin')));

CREATE OR REPLACE FUNCTION kaupaloki_private.validar_comprobante_capital()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE receipt text; object_path text;
BEGIN
 IF TG_OP='UPDATE' AND NEW.comprobante_url IS NOT DISTINCT FROM OLD.comprobante_url THEN RETURN NEW; END IF;
 IF nullif(btrim(NEW.comprobante_url),'') IS NULL THEN NEW.comprobante_url:=NULL; RETURN NEW; END IF;
 IF auth.uid() IS NULL OR coalesce(kaupaloki_private.staff_role(),'') NOT IN ('administrador','super_admin') THEN RAISE insufficient_privilege; END IF;
 FOREACH receipt IN ARRAY string_to_array(NEW.comprobante_url,',') LOOP
   IF TG_OP='UPDATE' AND receipt=ANY(string_to_array(OLD.comprobante_url,',')) THEN CONTINUE; END IF;
   object_path:=substr(receipt,9);
   IF split_part(receipt,'/',1)<>'storage:capital' OR split_part(receipt,'/',2)<>auth.uid()::text
     OR NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id='comprobantes' AND o.name=object_path AND o.owner_id=auth.uid()::text)
   THEN RAISE EXCEPTION 'El comprobante no corresponde a un archivo de Capital disponible para tu sesión.' USING ERRCODE='22023'; END IF;
 END LOOP;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION kaupaloki_private.validar_comprobante_capital() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION kaupaloki_private.validar_comprobante_capital() TO authenticated;
CREATE TRIGGER validar_comprobante_capital BEFORE INSERT OR UPDATE OF comprobante_url ON public.capital_movimientos FOR EACH ROW EXECUTE FUNCTION kaupaloki_private.validar_comprobante_capital();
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
  IF p_table IS NULL OR p_table NOT IN ('gastos', 'dispersiones', 'capital') THEN RAISE invalid_parameter_value; END IF;
  IF p_table='capital' AND actor NOT IN ('administrador','super_admin') THEN RAISE insufficient_privilege; END IF;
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
  ELSIF p_table='capital' THEN
    SELECT comprobante_url INTO current_receipt FROM public.capital_movimientos WHERE id=p_id FOR UPDATE;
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
  ELSIF p_table='capital' THEN
    UPDATE public.capital_movimientos SET comprobante_url=p_receipt WHERE id=p_id;
  ELSE
    UPDATE public.gastos SET comprobante_url=p_receipt WHERE id=p_id;
  END IF;
END;
$function$
;
