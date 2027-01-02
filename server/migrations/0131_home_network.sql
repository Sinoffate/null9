-- Where this server stands in its home network, for when the internet is gone. There is a row only
-- while the host wants members to learn it.
CREATE TABLE home_network (
    is_only boolean PRIMARY KEY DEFAULT true CHECK (is_only),
    address inet NOT NULL,
    -- Another one than outside, if another web proxy stands in front.
    port integer NOT NULL CHECK (port BETWEEN 1 AND 65535)
);
