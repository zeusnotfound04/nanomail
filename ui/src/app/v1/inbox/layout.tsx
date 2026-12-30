import type { Metadata } from "next";

// Inbox URLs identify a mailbox, so they must never reach a search index.
export const metadata: Metadata = {
  title: "Your Inbox",
  robots: { index: false, follow: false, noarchive: true },
};

export default function InboxLayout({ children }: { children: React.ReactNode }) {
  return children;
}
