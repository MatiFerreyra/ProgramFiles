"use client";
import {useEffect,useState} from "react";
import {supabase} from "../../../lib/supabase";
import Shop from "./shop";
type ShopProps=React.ComponentProps<typeof Shop>;
export default function ShopLoader({slug}:{slug:string}){
 const [data,setData]=useState<ShopProps|null>(null),[error,setError]=useState("");
 useEffect(()=>{let cancel=false;(async()=>{const {data:{session}}=await supabase.auth.getSession();if(!session){if(!cancel)setError("Ingresá a ProgramFiles para acceder a la vista privada de esta tienda.");return}const r=await supabase.rpc("shop_catalog",{p_slug:slug});if(cancel)return;if(r.error||!r.data){setError("Tienda no disponible para esta cuenta.");return}setData({...r.data,slug,config:r.data.config||{},products:(r.data.products||[]).map((p:ShopProps["products"][number])=>({...p,stock:Number(p.stock),price:Number(p.price),shop_old_price:p.shop_old_price==null?null:Number(p.shop_old_price)}))})})();return()=>{cancel=true}},[slug]);
 return data?<Shop {...data}/>:<main className="grid min-h-screen place-items-center bg-[#f5f0e6] p-6 text-[#424638]"><div className="max-w-md"><h1 className="font-serif text-4xl">{error?"Vista privada":"Cargando colección…"}</h1>{error&&<><p className="mt-3">{error}</p><a className="mt-6 inline-block rounded bg-[#62664f] p-3 text-white" href={"/login?next="+encodeURIComponent("/shop/"+slug)}>Ingresar a ProgramFiles</a></>}</div></main>
}
