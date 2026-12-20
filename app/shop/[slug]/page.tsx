import { getSupabaseAdmin } from "../../../lib/supabase-admin";
import Shop from "./shop";
export const dynamic = "force-dynamic";
export default async function Page({params}:{params:Promise<{slug:string}>}){
 const {slug}=await params;
 if(!/^[a-z0-9][a-z0-9-]{0,62}$/i.test(slug))return <Unavailable/>;
 try{
  const db=getSupabaseAdmin();
  const {data:tenant,error:tErr}=await db.from("tenants").select("id,name").eq("slug",slug).maybeSingle();
  if(tErr||!tenant)return <Unavailable/>;
  const {data:settings,error:sErr}=await db.from("tenant_settings").select("status,modules").eq("tenant_id",tenant.id).maybeSingle();
  if(sErr||settings?.status!=="active"||settings.modules?.ecommerce!==true)return <Unavailable/>;
  const {data,error}=await db.from("products").select("id,name,price,stock,category,shop_description,shop_image_url").eq("tenant_id",tenant.id).eq("shop_visible",true).order("name").limit(500);
  if(error)return <Unavailable/>;
  return <Shop name={tenant.name} products={(data||[]).filter(p=>Number(p.price)>0).map(p=>({...p,price:Number(p.price),stock:Math.max(0,Number(p.stock)||0),shop_image_url:p.shop_image_url?.startsWith("https://")?p.shop_image_url:null}))}/>;
 }catch{return <Unavailable/>}
}
function Unavailable(){return <main className="grid min-h-screen place-items-center bg-[#f5f0e6] p-6 text-[#424638]"><div><h1 className="font-serif text-4xl">Tienda no disponible</h1><p className="mt-3">El catálogo todavía no está habilitado o no puede consultarse.</p></div></main>}
