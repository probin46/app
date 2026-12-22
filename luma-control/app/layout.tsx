import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Luma Control",
  description: "Private Luma platform control centre",
  robots: { index: false, follow: false, noarchive: true, nosnippet: true }
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return <html lang="en"><body>{children}</body></html>;
}