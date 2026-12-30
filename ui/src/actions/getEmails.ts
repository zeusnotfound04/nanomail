
"use server";

import {prisma} from "@/lib/prisma";
import { cleanSenderEmail } from "./mailParser";
import { simpleParser } from "mailparser";

function decodeQuotedPrintable(encoded: string): string {
  return encoded
    .replace(/=\r?\n/g, '')
    .replace(/=([0-9A-F]{2})/gi, (_, hex) => String.fromCharCode(parseInt(hex, 16)));
}

function extractMimeParts(rawEmail: string): { html: string; text: string } {
  let html = '';
  let text = '';
  
  try {
    const boundaryMatch = rawEmail.match(/boundary=([^\s;]+)/i);
    
    if (!boundaryMatch) {
      return { html, text };
    }
    
    const boundary = boundaryMatch[1].replace(/['"]/g, '');
    
    const parts = rawEmail.split(`--${boundary}`);
    
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i];
      
      if (part.includes('Content-Type: text/html')) {
        const contentMatch = part.match(/Content-Transfer-Encoding: quoted-printable[\r\n]+\s*\r?\n([\s\S]+)$/);
        if (contentMatch) {
          html = decodeQuotedPrintable(contentMatch[1].trim());
        }
      }
      else if (part.includes('Content-Type: text/plain')) {
        const contentMatch = part.match(/Content-Transfer-Encoding: quoted-printable[\r\n]+\s*\r?\n([\s\S]+)$/);
        if (contentMatch) {
          text = decodeQuotedPrintable(contentMatch[1].trim());
        }
      }
    }
  } catch (error) {
    console.error('❌ Manual parsing error:', error);
  }
  
  return { html, text };
}

type PrismaEmail = {
  id: number;
  sender: string | null;
  recipients: string[];
  subject: string | null;
  body: string | null;
  size: bigint | null;
  created_at: Date | null;
}

export async function searchEmails(rcptQuery: string) {
  try {
    if (!prisma) {
      console.error("Prisma client is not initialized");
      throw new Error("Database connection error");
    }
    
    const sanitizedQuery = rcptQuery.trim().toLowerCase();
    if (!sanitizedQuery) {
      console.error("Empty recipient query");
      return [];
    }
    
    const username = sanitizedQuery.includes('@')
      ? sanitizedQuery.split('@')[0]
      : sanitizedQuery;

    const emailVariants = [
      `${username}@zeus.nanomail.in`,
    ];

    try {
      const emails = await prisma.emails.findMany({
        where: {
          recipients: {
            hasSome: emailVariants,
          },
        },
        select: {
          id: true,
          sender: true,
          recipients: true,
          subject: true,
          body: true,
          size: true,
          created_at: true,
        },
        take: 100, 
        orderBy: {
          created_at: "desc",
        },
      });
      
      if (emails.length === 0) {
        return [];
      }

      const output = await Promise.all(emails.map(async (email: PrismaEmail) => {
        
        let htmlContent = '';
        let textContent = '';
        let parsedSubject = email.subject || '';
        
        try {
          const manualParsed = extractMimeParts(email.body || '');
          
          if (manualParsed.html || manualParsed.text) {
            htmlContent = manualParsed.html;
            textContent = manualParsed.text;
            
            if (!parsedSubject && email.body) {
              const subjectMatch = email.body.match(/^Subject:\s*(.+?)$/mi);
              if (subjectMatch) {
                parsedSubject = subjectMatch[1].trim();
              }
            }
            
          } else {
            const emailBuffer = Buffer.from(email.body || '', 'utf-8');
            const parsed = await simpleParser(emailBuffer);
            
            if (parsed.html && typeof parsed.html === 'string') {
              htmlContent = parsed.html;
            } else if (parsed.textAsHtml) {
              htmlContent = parsed.textAsHtml;
            }
            
            textContent = parsed.text || '';
            parsedSubject = parsed.subject || email.subject || '';
            
          }
        } catch (error) {
          console.error('❌ Failed to parse email:', email.id, error);
          textContent = email.body || '';
        }
        
        return {
          id: email.id,
          date: email.created_at || new Date(),
          mail_from: cleanSenderEmail(email.sender) || "",
          rcpt_to: email.recipients,
          subject: parsedSubject,
          htmlContent,
          textContent,
          size: Number(email.size || 0),
        };
      }));
      return output;
    } catch (dbError: unknown) {
      if (dbError instanceof Error) {
        console.error("Database query error:", dbError);
        throw new Error(`Database query failed: ${dbError.message}`);
      } else {
        console.error("Unknown database query error:", dbError);
        throw new Error("Database query failed due to an unknown error.");
      }
    }
    
  } catch (error) {
    console.error("Error in searchEmails:", error);
    return [];
  }
}


