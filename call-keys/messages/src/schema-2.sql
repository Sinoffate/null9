-- Version 2, for a file of version 1.

-- The words in the pictures of messages, for search. The row is 16 times that of the message,
-- and the place of the file in it. A message has 10 files at most.
CREATE VIRTUAL TABLE picture_word USING fts5 (words, tokenize = 'unicode61 remove_diacritics 0');
-- As for the table `word`.
INSERT INTO picture_word (picture_word, rank) VALUES ('secure-delete', 1);
