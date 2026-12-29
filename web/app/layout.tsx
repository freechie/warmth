import type { Metadata, Viewport } from "next";
import { Google_Sans, Geist_Mono } from "next/font/google";
import { DARK_MEDIA_QUERY, THEME_STORAGE_KEY } from "@/lib/links";
import "./globals.css";

const googleSans = Google_Sans({
  variable: "--font-google-sans",
  subsets: ["latin"],
  adjustFontFallback: false,
});

const geistMono = Geist_Mono({
  variable: "--font-geist-mono",
  subsets: ["latin"],
});

export const metadata: Metadata = {
  title: "Warmth for macOS — Menu Bar & CLI Night Shift Control",
  description:
    "Set your screen warmth from the menu bar or CLI instead of digging through System Settings. Unlock gradual evening ramps and intensity maximums with Warmth Pro.",
  openGraph: {
    title: "Warmth for macOS",
    description:
      "Set your screen warmth from the menu bar or CLI instead of digging through System Settings. Evening ramp and intensity maximums available in Warmth Pro for up to 2 Macs.",
    type: "website",
  },
};

export const viewport: Viewport = {
  colorScheme: "light dark",
};

const themeScript = `(function(){try{var t=localStorage.getItem(${JSON.stringify(THEME_STORAGE_KEY)});var d=t==="dark"||(t!=="light"&&window.matchMedia(${JSON.stringify(DARK_MEDIA_QUERY)}).matches);document.documentElement.classList.toggle("dark",d);document.documentElement.style.colorScheme=d?"dark":"light";}catch(e){}})();`;

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html
      lang="en"
      suppressHydrationWarning
      className={`${googleSans.variable} ${geistMono.variable} h-full scroll-smooth antialiased`}
    >
      <head>
        <script dangerouslySetInnerHTML={{ __html: themeScript }} />
      </head>
      <body className="min-h-full bg-[#f5f5f7] font-sans text-[#1d1d1f] selection:bg-amber-500/25 dark:bg-[#1c1c1e] dark:text-[#f5f5f7]">
        {children}
      </body>
    </html>
  );
}
