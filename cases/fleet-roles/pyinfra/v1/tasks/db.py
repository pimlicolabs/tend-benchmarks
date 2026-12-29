# The db role: Redis on localhost and the host's own address, with the memory
# limit of the group.
from pyinfra.operations import apt, files, systemd

apt.packages(
    name="Install Redis",
    packages=["redis-server"],
    update=True,
    cache_time=3600,
)

redis_conf = files.template(
    name="Render the Redis config",
    src="templates/redis.conf.j2",
    dest="/etc/redis/redis.conf",
    user="redis",
    group="redis",
    mode="640",
)

systemd.service(
    name="Restart Redis",
    service="redis-server",
    restarted=True,
    _if=redis_conf.did_change,
)

systemd.service(
    name="Start Redis and enable it at boot",
    service="redis-server",
    running=True,
    enabled=True,
)
