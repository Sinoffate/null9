-- False for a stream whose maker said that it is not the one they planned.
ALTER TABLE streams ADD COLUMN may_be_planned boolean NOT NULL DEFAULT true;
