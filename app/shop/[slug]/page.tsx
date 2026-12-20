import ShopLoader from "./loader";
export default async function Page({params}:{params:Promise<{slug:string}>}){return <ShopLoader slug={(await params).slug}/>}
