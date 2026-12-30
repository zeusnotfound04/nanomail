import type { Metadata } from "next";
import localFont from "next/font/local";
import "./globals.css";
import Footer from "@/components/Footer";
import { SpeedInsights } from "@vercel/speed-insights/next";
import QueryProvider from "@/providers/query-provider";
import { AUTHOR, SITE_DESCRIPTION, SITE_NAME, SITE_TITLE, SITE_URL } from "@/lib/site";

const inter = localFont({
  src: [
    { path: "./fonts/InterVariable.woff2", weight: "100 900", style: "normal" },
    { path: "./fonts/InterVariable-Italic.woff2", weight: "100 900", style: "italic" },
  ],
  variable: "--font-inter",
  display: "swap",
});

export const metadata: Metadata = {
  metadataBase: new URL(SITE_URL),
  title: { default: SITE_TITLE, template: `%s | ${SITE_NAME}` },
  description: SITE_DESCRIPTION,
  applicationName: SITE_NAME,
  keywords: [
    "temporary email",
    "temp mail",
    "disposable email",
    "disposable email address",
    "throwaway email",
    "burner email",
    "fake email for verification",
    "10 minute mail alternative",
    "free temporary inbox",
    "anonymous email inbox",
    "email without signup",
    "NanoMail",
  ],
  authors: [{ name: `${AUTHOR.name} (${AUTHOR.alias})`, url: AUTHOR.url }],
  creator: `${AUTHOR.name} (${AUTHOR.alias})`,
  publisher: AUTHOR.name,
  category: "technology",
  openGraph: {
    type: "website",
    siteName: SITE_NAME,
    locale: "en_US",
  },
  twitter: {
    card: "summary_large_image",
    creator: AUTHOR.twitter,
  },
  robots: {
    index: true,
    follow: true,
    googleBot: { index: true, follow: true, "max-image-preview": "large", "max-snippet": -1 },
  },
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en" suppressHydrationWarning>
      <body
        className={`${inter.variable} font-sans antialiased`}
        suppressHydrationWarning
      >
        <QueryProvider>
          <SpeedInsights/>
          {children}
          <Footer />
        </QueryProvider>
      </body>
    </html>
  );
}
