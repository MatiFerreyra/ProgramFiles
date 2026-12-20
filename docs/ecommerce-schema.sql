-- Apply to a test database first. Existing RLS remains unchanged.
begin;
alter table public.products add column if not exists shop_visible boolean not null default false;
alter table public.products add column if not exists shop_description text;
alter table public.products add column if not exists shop_image_url text;
create index if not exists products_shop_visible_tenant on public.products(tenant_id) where shop_visible;
commit;
-- Enable ecommerce for the intended tenant from its CEO module settings only.
-- No data is imported, and no existing tenant is opted in automatically.
