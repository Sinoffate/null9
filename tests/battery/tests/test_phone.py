import unittest

import phone

# As Android 14 writes it. 11,000 is Null9 here.
TEXT = """9,0,i,vers,36,214,AP1A,AP1A
9,0,i,uid,11000,io.github.sinoffate.null9
9,0,l,bt,0,3600000,3480000,3600000,3480000,1798761600000,3540000,3420000,4400,4300,4400,0
9,0,l,dc,4,5,0,4,220,214,0,0,0,0
9,0,l,m,60000,0,0,3400000,1800000,0,60000,0,2,0,0,0,0,10,0,0,0,0,0,0,0
9,11000,l,cpu,300000,60000,0
9,11000,l,nt,1000000,2000000,0,0,90000,18000,0,0,1800000000,10
9,11000,l,pwi,uid,61.5,0,0,0
9,10002,l,pwi,uid,12.5,0,0,0
9,0,l,pwi,scrn,8,0,0,0
9,11000,u,cpu,1,1,0
"""


class PhoneTest(unittest.TestCase):
    def setUp(self):
        self.found = phone.read(TEXT, "11000")

    def test_reads_what_android_wrote(self):
        self.assertEqual(self.found["whole"], {
            "minutes": 60, "awake": 58, "dark": 59, "capacity": 4400, "mah": 220, "dark_mah": 214,
            "radio": 30})
        self.assertEqual(self.found["app"], {
            "work": 360, "bytes": 3000000, "packets": 108000, "mah": 61.5})
        self.assertEqual(self.found["others mah"], 12.5)

    def test_says_it_in_an_hour(self):
        text = "\n".join(phone.report(self.found, 76, "A phone, Android 14"))
        self.assertIn("220 mAh, in an hour 220 mAh, 5.0 % of a full battery", text)
        self.assertIn("Null9's work: 100.0 ms in each second", text)
        self.assertIn("Null9's packets: 30.0 in each second", text)
        self.assertNotIn("don't compare", text)

    def test_a_phone_that_says_little(self):
        text = TEXT.replace(",dc,4,5,0,4,220,214", ",dc,4,5,0,4,0,0").replace("9,11000,l", "9,11000,x")
        said = "\n".join(phone.report(phone.read(text, "11000"), 76, "A phone"))
        self.assertIn("The whole phone used: Android does not say", said)

    def test_says_when_the_screen_was_on(self):
        text = TEXT.replace(",3540000,", ",1800000,")
        self.assertIn("don't compare", "\n".join(phone.report(phone.read(text, "11000"), 76, "")))

    def test_never_unplugged(self):
        text = TEXT.replace("bt,0,3600000", "bt,0,0")
        self.assertIn("not off the cable", phone.report(phone.read(text, "11000"), 76, "")[0])


if __name__ == "__main__":
    unittest.main()
