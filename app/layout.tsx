import "./globals.css";
import "../components/MarketingLanding.css";

export const metadata = {
  title: "ProgramFiles | Sistema de gestión para empresas",
  description: "Clientes, ventas, inventario, cobros, agenda y web en una sola plataforma.",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return <html lang="es"><body className="bg-slate-100 text-slate-900 font-sans antialiased">{children}</body></html>;
}