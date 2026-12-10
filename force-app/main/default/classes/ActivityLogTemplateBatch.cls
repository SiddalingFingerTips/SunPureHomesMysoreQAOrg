/**
 * ActivityLogTemplateBatch
 * ------------------------
 * One-time fill of Email HTML (the email exactly as sent, with its styling) on Email rows saved
 * before that field existed:
 *  1. the original email behind an old Task (EmailMessage) when there is one;
 *  2. else the Email Template it was sent from, rendered again for the same record - matched by
 *     subject (template subject with its merge fields), else by content (the row's text against
 *     the template's text, for templates whose subject changed or that a flow sent with its own
 *     subject) - for the Lead, the Site Visit (the row's visit, else the lead's visit of that time)
 *     or the Follow Up (named in the subject, else the lead's follow-up of that time);
 *  3. else the saved formatted body / text (links made clickable).
 * Rows that already have a formatted Email HTML are left as they are.
 * Run: Database.executeBatch(new ActivityLogTemplateBatch(), 20);   (also chained after the email fill)
 */
public without sharing class ActivityLogTemplateBatch implements Database.Batchable<SObject>, Database.Stateful {

    public Integer original = 0;
    public Integer rebuilt = 0;
    public Integer kept = 0;

    private static final Pattern TOKEN = Pattern.compile('\\{!([^}]+)\\}|\\{\\{\\{([^}]+)\\}\\}\\}|\\[\\[([^\\]]+)\\]\\]');
    private static final Pattern FORMATTED = Pattern.compile('(?i)<(p|div|table|td|span|h[1-6]|img)[\\s>]');
    private static final String ENTITY_LEAD = 'Lead';
    private static final String ENTITY_VISIT = 'Site_Visit__c';
    private static final String ENTITY_FOLLOW_UP = 'Follow_Up__c';
    /** Share of a template's words that must be in the row's text for a content match. */
    private static final Decimal CONTENT_MATCH = 0.6;
    private static final Integer MIN_WORDS = 8;

    /** A template: its subject as a pattern, the merge fields in it, its words and the record it renders for. */
    public class Tpl {
        public Id id;
        public String name;
        public Pattern subject;
        public List<String> tokens = new List<String>();
        public Set<String> words = new Set<String>();
        public String entity;
        public Integer literal = 0;
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        return Database.getQueryLocator([
            SELECT Id, Subject__c, Lead__c, Site_Visit__c, Logged_At__c, Old_Task_Id__c, Email_Body__c, Email_Html__c, Details__c
            FROM Activity_Log__c WHERE Type__c = :ActivityLogService.EMAIL
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Activity_Log__c> scope) {
        List<Activity_Log__c> rows = new List<Activity_Log__c>();
        for (Activity_Log__c a : scope) if (!isFormatted(a.Email_Html__c)) rows.add(a);
        if (rows.isEmpty()) return;

        // 1. original email behind the old Task
        Set<Id> taskIds = new Set<Id>();
        for (Activity_Log__c a : rows) if (a.Old_Task_Id__c != null) taskIds.add(a.Old_Task_Id__c);
        Map<Id, String> originalOf = new Map<Id, String>();
        if (!taskIds.isEmpty()) {
            for (EmailMessage e : [SELECT ActivityId, HtmlBody FROM EmailMessage WHERE ActivityId IN :taskIds]) {
                if (String.isNotBlank(e.HtmlBody)) originalOf.put(e.ActivityId, e.HtmlBody);
            }
        }

        // 2. template per remaining row + the records to render for
        List<Tpl> tpls = templates();
        Map<Id, Tpl> tplOf = new Map<Id, Tpl>();
        Map<Id, String> fuNameOf = new Map<Id, String>();
        Set<String> fuNames = new Set<String>();
        Set<Id> leadIds = new Set<Id>();
        for (Activity_Log__c a : rows) {
            if (a.Old_Task_Id__c != null && originalOf.containsKey(a.Old_Task_Id__c)) continue;
            Tpl hit = null;
            String subject = cleanSubject(a.Subject__c);
            for (Tpl t : tpls) {
                Matcher m = t.subject.matcher(subject);
                if (!m.matches()) continue;
                hit = t;
                for (Integer i = 0; i < t.tokens.size(); i++) {
                    if (t.tokens[i].equalsIgnoreCase(ENTITY_FOLLOW_UP + '.Name')) { fuNameOf.put(a.Id, m.group(i + 1)); fuNames.add(m.group(i + 1)); }
                }
                break;
            }
            if (hit == null) hit = byContent(tpls, textOf(a));
            if (hit == null) continue;
            tplOf.put(a.Id, hit);
            if (a.Lead__c != null) leadIds.add(a.Lead__c);
        }
        Map<String, Id> fuByName = new Map<String, Id>();
        if (!fuNames.isEmpty()) for (Follow_Up__c f : [SELECT Id, Name FROM Follow_Up__c WHERE Name IN :fuNames]) fuByName.put(f.Name, f.Id);
        Map<Id, List<SObject>> visitsOf = leadIds.isEmpty() ? new Map<Id, List<SObject>>()
            : byLead([SELECT Id, Lead__c, CreatedDate FROM Site_Visit__c WHERE Lead__c IN :leadIds ORDER BY CreatedDate]);
        Map<Id, List<SObject>> followUpsOf = leadIds.isEmpty() ? new Map<Id, List<SObject>>()
            : byLead([SELECT Id, Lead__c, CreatedDate FROM Follow_Up__c WHERE Lead__c IN :leadIds ORDER BY CreatedDate]);

        List<Activity_Log__c> changed = new List<Activity_Log__c>();
        for (Activity_Log__c a : rows) {
            Activity_Log__c u = new Activity_Log__c(Id = a.Id);
            String html = a.Old_Task_Id__c == null ? null : originalOf.get(a.Old_Task_Id__c);
            if (html != null) {
                original++;
            } else {
                html = render(tplOf.get(a.Id), a, fuByName.get(fuNameOf.get(a.Id)), visitsOf, followUpsOf);
                if (html != null) {
                    rebuilt++;
                    u.Email_Body__c = html.abbreviate(131072);
                } else {
                    kept++;
                    html = isFormatted(a.Email_Body__c) ? a.Email_Body__c : ActivityLogService.htmlOf(textOf(a));
                }
            }
            if (String.isBlank(html)) continue;
            u.Email_Html__c = html.abbreviate(131072);
            changed.add(u);
        }
        for (Database.SaveResult r : Database.update(changed, false, AccessLevel.SYSTEM_MODE)) {
            if (!r.isSuccess()) System.debug(LoggingLevel.ERROR, 'Email HTML fill: ' + r.getErrors()[0].getMessage());
        }
    }

    public void finish(Database.BatchableContext bc) {
        System.debug(LoggingLevel.INFO, 'Activity Log email HTML: ' + original + ' original, ' + rebuilt + ' from template, ' + kept + ' as saved');
    }

    // ---------------------------------------------------------------- helpers

    private static String render(Tpl t, Activity_Log__c a, Id namedFollowUp,
                                 Map<Id, List<SObject>> visitsOf, Map<Id, List<SObject>> followUpsOf) {
        if (t == null) return null;
        Id whoId = null;
        Id whatId = null;
        if (t.entity == ENTITY_LEAD) whoId = a.Lead__c;
        else if (t.entity == ENTITY_VISIT) whatId = a.Site_Visit__c != null ? a.Site_Visit__c : latest(visitsOf.get(a.Lead__c), a.Logged_At__c);
        else if (t.entity == ENTITY_FOLLOW_UP) whatId = namedFollowUp != null ? namedFollowUp : latest(followUpsOf.get(a.Lead__c), a.Logged_At__c);
        if (whoId == null && whatId == null) return null;
        try {
            String html = Messaging.renderStoredEmailTemplate(t.id, whoId, whatId).getHtmlBody();
            return String.isBlank(html) ? null : LeadSlaMonitor.fillTokens(html);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'Template not rendered for ' + a.Id + ': ' + e.getMessage());
            return null;
        }
    }

    /** The saved text of a row (formatted body without tags, else Details). */
    private static String textOf(Activity_Log__c a) {
        if (String.isNotBlank(a.Email_Body__c)) return a.Email_Body__c.replaceAll('<br\\s*/?>', '\n').stripHtmlTags();
        return a.Details__c;
    }

    /** The template whose words are best found in the text (at least CONTENT_MATCH of them). */
    public static Tpl byContent(List<Tpl> tpls, String text) {
        Set<String> have = words(text);
        if (have.size() < MIN_WORDS) return null;
        Tpl best = null;
        Decimal bestScore = 0;
        for (Tpl t : tpls) {
            if (t.words.size() < MIN_WORDS) continue;
            Integer found = 0;
            for (String w : t.words) if (have.contains(w)) found++;
            Decimal score = Decimal.valueOf(found) / t.words.size();
            if (score >= CONTENT_MATCH && score > bestScore) { best = t; bestScore = score; }
        }
        return best;
    }

    public static Set<String> words(String text) {
        Set<String> out = new Set<String>();
        if (String.isBlank(text)) return out;
        for (String w : text.toLowerCase().split('[^a-z]+')) if (w.length() >= 4) out.add(w);
        return out;
    }

    public static Boolean isFormatted(String body) {
        return String.isNotBlank(body) && FORMATTED.matcher(body).find();
    }

    /** Row subject without the lead-copy prefix ("Email: ") and sent-time suffix (" (01 Dec 2026, 6:00 PM)"). */
    public static String cleanSubject(String subject) {
        if (subject == null) return '';
        String s = subject.trim();
        String prefix = Label.Email_Activity_Subject.substringBefore('{0}');
        if (String.isNotBlank(prefix) && s.startsWith(prefix)) s = s.substring(prefix.length());
        return s.replaceAll('\\s*\\(\\d{1,2} \\w{3} \\d{4},[^)]*\\)$', '').trim();
    }

    /** Active HTML / custom templates of this org, longest fixed subject text first. */
    public static List<Tpl> templates() {
        List<Tpl> out = new List<Tpl>();
        for (EmailTemplate e : [SELECT Id, DeveloperName, Subject, HtmlValue, Body FROM EmailTemplate
                                WHERE IsActive = true AND NamespacePrefix = null AND TemplateType IN ('custom', 'html')]) {
            if (String.isBlank(e.Subject)) continue;
            Tpl t = new Tpl();
            t.id = e.Id;
            t.name = e.DeveloperName;
            String regex = '';
            Matcher m = TOKEN.matcher(e.Subject);
            Integer pos = 0;
            while (m.find()) {
                String lit = e.Subject.substring(pos, m.start());
                if (lit != '') regex += Pattern.quote(lit);
                t.literal += lit.length();
                regex += '(.*?)';
                t.tokens.add(m.group(1) != null ? m.group(1) : (m.group(2) != null ? m.group(2) : m.group(3)));
                pos = m.end();
            }
            String tail = e.Subject.substring(pos);
            if (tail != '') { regex += Pattern.quote(tail); t.literal += tail.length(); }
            // merge values may be blank in the sent subject: allow the surrounding spaces to differ
            t.subject = Pattern.compile('^\\s*' + regex.replace(' ', '\\E\\s*\\Q').replace('\\Q\\E', '') + '\\s*$');
            String body = e.HtmlValue != null ? e.HtmlValue : (e.Body == null ? '' : e.Body);
            String all = e.Subject + ' ' + body;
            t.entity = all.contains(ENTITY_FOLLOW_UP + '.') ? ENTITY_FOLLOW_UP
                     : all.contains(ENTITY_VISIT + '.') ? ENTITY_VISIT
                     : all.contains(ENTITY_LEAD + '.') ? ENTITY_LEAD : null;
            // fixed words of the template (merge fields removed) for the content match
            t.words = words(TOKEN.matcher(body.replaceAll('(?is)<style.*?</style>', '')).replaceAll(' ').stripHtmlTags());
            if (t.entity != null) out.add(t);
        }
        // most specific subject first
        for (Integer i = 0; i < out.size(); i++) {
            for (Integer j = i + 1; j < out.size(); j++) {
                if (out[j].literal > out[i].literal) { Tpl x = out[i]; out[i] = out[j]; out[j] = x; }
            }
        }
        return out;
    }

    private static Map<Id, List<SObject>> byLead(List<SObject> recs) {
        Map<Id, List<SObject>> out = new Map<Id, List<SObject>>();
        for (SObject r : recs) {
            Id l = (Id) r.get('Lead__c');
            if (!out.containsKey(l)) out.put(l, new List<SObject>());
            out.get(l).add(r);
        }
        return out;
    }

    /** The record created last at or before the email (else the first one after it). */
    private static Id latest(List<SObject> recs, Datetime at) {
        if (recs == null || recs.isEmpty()) return null;
        Id best = null;
        for (SObject r : recs) {
            if (at == null || (Datetime) r.get('CreatedDate') <= at) best = r.Id;
        }
        return best != null ? best : recs[0].Id;
    }
}