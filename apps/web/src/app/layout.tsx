import type { Metadata } from 'next';
import './globals.css';

export const metadata: Metadata = {
  title: 'stackpilot',
  description:
    'Control tower for deploying and operating Next.js + Supabase apps',
};

// System fonts keep builds hermetic: next/font/google would download fonts at build time,
// which fails in network-restricted CI. A Korean web font will be chosen with the real UI.
export default function RootLayout({ children }: LayoutProps<'/'>) {
  return (
    <html lang="en" className="h-full antialiased">
      <body className="flex min-h-full flex-col">{children}</body>
    </html>
  );
}
