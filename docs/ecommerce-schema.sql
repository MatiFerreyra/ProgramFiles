-- ProgramFiles legacy-schema ecommerce: additive, no existing data or profiles changed.
begin;
create schema if not exists pf_shop_private;
revoke all on schema pf_shop_private from public;
grant usage on schema pf_shop_private to authenticated;
create table if not exists public.company_shop_settings (
 tenant_id uuid primary key references public.companies(id) on delete cascade,
 slug text unique not null check (slug ~ '^[a-z0-9][a-z0-9-]{0,62}$'),
 shop_config jsonb not null default '{}'::jsonb
);
create table if not exists public.products (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.companies(id) on delete cascade,
 name text not null, price numeric not null default 0 check(price>=0), cost numeric not null default 0 check(cost>=0),
 stock integer not null default 0 check(stock>=0), sku text, category text, created_at timestamptz not null default now(),
 shop_visible boolean not null default false, shop_description text, shop_image_url text, shop_old_price numeric,
 supplier_reference jsonb not null default '{}'::jsonb
);
create table if not exists public.suppliers (
 id uuid primary key default gen_random_uuid(), tenant_id uuid not null references public.companies(id) on delete cascade,
 name text not null,email text,phone text,notes text,created_at timestamptz not null default now()
);
-- Retain all previous allowed module keys.
alter table public.company_modules drop constraint if exists company_modules_module_key_check;
alter table public.company_modules add constraint company_modules_module_key_check check(module_key in ('dashboard','clientes','servicios','documentos','facturas','pagos','soporte','inventory','ecommerce','suppliers'));
alter table public.company_shop_settings enable row level security;
alter table public.products enable row level security;
alter table public.suppliers enable row level security;
revoke all on public.company_shop_settings,public.products,public.suppliers from anon,authenticated;
grant select,update(shop_config) on public.company_shop_settings to authenticated;
grant select,insert,update,delete on public.products,public.suppliers to authenticated;
create policy company_shop_config_read on public.company_shop_settings for select to authenticated using(public.can_access_company(tenant_id));
create policy company_shop_config_write on public.company_shop_settings for update to authenticated using(public.can_access_company(tenant_id) and exists(select 1 from public.companies c where c.id=tenant_id and c.status='active')) with check(public.can_access_company(tenant_id));
create policy company_products_manage on public.products for all to authenticated using(public.can_access_company(tenant_id) and exists(select 1 from public.companies c join public.company_modules m on m.company_id=c.id and m.module_key='inventory' and m.enabled where c.id=tenant_id and c.status='active')) with check(public.can_access_company(tenant_id) and exists(select 1 from public.companies c join public.company_modules m on m.company_id=c.id and m.module_key='inventory' and m.enabled where c.id=tenant_id and c.status='active'));
create policy company_suppliers_manage on public.suppliers for all to authenticated using(public.can_access_company(tenant_id) and exists(select 1 from public.companies c join public.company_modules m on m.company_id=c.id and m.module_key='suppliers' and m.enabled where c.id=tenant_id and c.status='active')) with check(public.can_access_company(tenant_id) and exists(select 1 from public.companies c join public.company_modules m on m.company_id=c.id and m.module_key='suppliers' and m.enabled where c.id=tenant_id and c.status='active'));
create index if not exists products_shop_visible_tenant on public.products(tenant_id) where shop_visible;
-- Private preview catalog is only accessible to existing authenticated company members.
create or replace function pf_shop_private.catalog(p_slug text)
returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('tenantId',c.id,'name',c.name,'config',jsonb_build_object('headline',s.shop_config->>'headline','subtitle',s.shop_config->>'subtitle','hero_image',s.shop_config->>'hero_image','announcement',s.shop_config->>'announcement','instagram',s.shop_config->>'instagram','test_orders',s.shop_config->'test_orders'),'products',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'price',p.price,'stock',p.stock,'category',p.category,'shop_description',p.shop_description,'shop_image_url',p.shop_image_url,'shop_old_price',p.shop_old_price) order by p.name) from public.products p where p.tenant_id=c.id and p.shop_visible and p.price>0),'[]'::jsonb))
 from public.companies c join public.company_shop_settings s on s.tenant_id=c.id join public.company_modules m on m.company_id=c.id and m.module_key='ecommerce' and m.enabled
 where s.slug=p_slug and c.status='active' and auth.uid() is not null and public.can_access_company(c.id);
$$;
revoke all on function pf_shop_private.catalog(text) from public,anon;
grant execute on function pf_shop_private.catalog(text) to authenticated;
create or replace function public.shop_catalog(p_slug text) returns jsonb language sql stable security invoker set search_path='' as $$ select pf_shop_private.catalog(p_slug) $$;
revoke all on function public.shop_catalog(text) from public,anon;
grant execute on function public.shop_catalog(text) to authenticated;
create table if not exists public.shop_orders (
 id uuid primary key default gen_random_uuid(),
 tenant_id uuid not null references public.companies(id) on delete cascade,
 request_id uuid not null,
 actor_user_id uuid not null,
 alias text not null,
 items jsonb not null,
 total numeric not null check(total>=0),
 status text not null default 'reserved_test' check(status in ('reserved_test','completed_test','cancelled_test')),
 created_at timestamptz not null default now(),
 unique(tenant_id,request_id)
);
alter table public.shop_orders enable row level security;
revoke all on public.shop_orders from anon, authenticated;
grant select on public.shop_orders to authenticated;
grant select,insert,update on public.shop_orders to service_role;
drop policy if exists shop_orders_read on public.shop_orders;
create policy shop_orders_read on public.shop_orders for select to authenticated using (public.can_access_company(tenant_id));
create index if not exists shop_orders_by_tenant on public.shop_orders(tenant_id,created_at desc);
-- Only trusted API server can perform test stock transactions. No direct RPC access by users.
create or replace function pf_shop_private.create_test_order(p_tenant uuid,p_request uuid,p_alias text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare item record; product record; details jsonb:='[]'::jsonb; amount numeric:=0; result public.shop_orders%rowtype;
begin
 if auth.uid() is null or p_request is null or p_alias is null or length(trim(p_alias)) not between 1 and 50 or jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) not between 1 and 20 then raise exception 'Pedido inválido'; end if;
 -- serialize test checkouts per tenant and enforce idempotency
 perform pg_advisory_xact_lock(hashtextextended(p_tenant::text,0));
 if not public.can_access_company(p_tenant) or not exists(select 1 from public.company_shop_settings s join public.companies c on c.id=s.tenant_id join public.company_modules m on m.company_id=c.id and m.module_key='ecommerce' and m.enabled where s.tenant_id=p_tenant and c.status='active' and s.shop_config->>'test_orders'='true') then raise exception 'Tienda de prueba no habilitada'; end if;
 select * into result from public.shop_orders where tenant_id=p_tenant and request_id=p_request;
 if found then return jsonb_build_object('id',result.id,'total',result.total,'status',result.status); end if;
 for item in select x.id,sum(x.qty)::int qty from jsonb_to_recordset(p_items) as x(id uuid,qty int) group by x.id order by x.id
 loop
  if item.id is null or item.qty is null or item.qty not between 1 and 20 then raise exception 'Cantidad inválida'; end if;
  select id,name,price,stock into product from public.products where tenant_id=p_tenant and id=item.id and shop_visible=true for update;
  if not found or coalesce(product.stock,0)<item.qty or product.price<=0 then raise exception 'Stock o precio no disponible'; end if;
  update public.products set stock=stock-item.qty where tenant_id=p_tenant and id=item.id;
  amount:=amount+product.price*item.qty;
  details:=details||jsonb_build_array(jsonb_build_object('id',product.id,'name',product.name,'qty',item.qty,'price',product.price));
 end loop;
 insert into public.shop_orders(tenant_id,actor_user_id,request_id,alias,items,total) values(p_tenant,auth.uid(),p_request,trim(p_alias),details,amount) returning * into result;
 return jsonb_build_object('id',result.id,'total',result.total,'status',result.status);
end $$;
revoke all on function pf_shop_private.create_test_order(uuid,uuid,text,jsonb) from public,anon,authenticated;
grant execute on function pf_shop_private.create_test_order(uuid,uuid,text,jsonb) to authenticated;
create or replace function pf_shop_private.set_test_order_status(p_tenant uuid,p_order uuid,p_status text)
returns text language plpgsql security definer set search_path='' as $$
declare o public.shop_orders%rowtype; item record;
begin
 if auth.uid() is null or not public.can_access_company(p_tenant) or not exists(select 1 from public.companies where id=p_tenant and status='active') or not exists(select 1 from public.company_modules where company_id=p_tenant and module_key='ecommerce' and enabled) or p_status not in ('completed_test','cancelled_test') then raise exception 'Estado inválido'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_tenant::text,0));
 select * into o from public.shop_orders where tenant_id=p_tenant and id=p_order for update;
 if not found then raise exception 'Pedido no encontrado'; end if;
 if o.status=p_status then return o.status; end if;
 if o.status<>'reserved_test' then raise exception 'Pedido ya cerrado'; end if;
 if p_status='cancelled_test' then
   for item in select * from jsonb_to_recordset(o.items) as x(id uuid,qty int) order by id loop
     update public.products set stock=stock+item.qty where id=item.id and tenant_id=p_tenant;
     if not found then raise exception 'No se puede cancelar: producto eliminado'; end if;
   end loop;
 end if;
 update public.shop_orders set status=p_status where id=p_order and tenant_id=p_tenant;
 return p_status;
end $$;
revoke all on function pf_shop_private.set_test_order_status(uuid,uuid,text) from public,anon,authenticated;
grant execute on function pf_shop_private.set_test_order_status(uuid,uuid,text) to authenticated;


create or replace function public.shop_create_test_order(p_tenant uuid,p_request uuid,p_alias text,p_items jsonb) returns jsonb language sql security invoker set search_path='' as $$ select pf_shop_private.create_test_order(p_tenant,p_request,p_alias,p_items) $$;
revoke all on function public.shop_create_test_order(uuid,uuid,text,jsonb) from public,anon;
grant execute on function public.shop_create_test_order(uuid,uuid,text,jsonb) to authenticated;
create or replace function public.shop_set_test_order_status(p_tenant uuid,p_order uuid,p_status text) returns text language sql security invoker set search_path='' as $$ select pf_shop_private.set_test_order_status(p_tenant,p_order,p_status) $$;
revoke all on function public.shop_set_test_order_status(uuid,uuid,text) from public,anon;
grant execute on function public.shop_set_test_order_status(uuid,uuid,text) to authenticated;
commit;
