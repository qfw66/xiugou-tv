-- Match only the retired host, including valid subpaths and explicit HTTPS ports.
DELETE FROM mirrors
WHERE lower(prefix) LIKE 'https://ghproxy.imciel.com/%'
   OR lower(prefix) LIKE 'https://ghproxy.imciel.com:443/%';

-- A fresh seven-row database must supersede the previous seed's revision 9.
UPDATE mirror_manifest SET revision = 10 WHERE singleton = 1 AND revision < 10;
