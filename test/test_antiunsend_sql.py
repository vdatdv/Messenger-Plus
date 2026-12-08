"""Offline SQL regression test; not a runtime Messenger integration test."""
import json
import pathlib
import re
import sqlite3
import unittest

SOURCE = (pathlib.Path(__file__).resolve().parents[1] / "src/Features/Privacy/MSGPAntiUnsendHooks.xm").read_text()
SQL = json.loads(re.search(r'kReplacement\[\] = (".*");', SOURCE).group(1))

class RetentionTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.db.execute("CREATE TABLE client_messages(pk INTEGER PRIMARY KEY, is_hidden INTEGER, is_tombstoned INTEGER, message_expire_authoritative_ts_ms INTEGER, message_delete_authoritative_ts_ms INTEGER, message_ephemerality_type INTEGER, text TEXT)")
    def run_case(self, reason, ephemeral, expiry, text, expected):
        self.db.execute("INSERT INTO client_messages VALUES(1,0,0,?,NULL,?,?)", (expiry, ephemeral, text))
        self.db.execute(SQL, (reason,)*5+(1,))
        self.assertEqual(self.db.execute("SELECT is_hidden,is_tombstoned,text FROM client_messages").fetchone(), expected)
    def test_eligible_text(self):
        self.run_case(1,0,None,"hello",(0,0,"hello\n[Deleted message]"))
    def test_other_reason(self):
        self.run_case(0,0,None,"hello",(1,1,None))
    def test_ephemeral(self):
        self.run_case(1,8,123,"hello",(1,1,None))
    def test_missing_text(self):
        self.run_case(1,0,None,None,(1,1,None))
    def test_expiry(self):
        self.run_case(1,0,123,"hello",(1,1,None))

if __name__ == "__main__":
    unittest.main()
