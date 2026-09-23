bool shouldAcceptLiveLocationSnapshot({
  required DateTime? incomingTimestamp,
  required DateTime? lastAcceptedTimestamp,
}) {
  if (lastAcceptedTimestamp == null) {
    return true;
  }

  if (incomingTimestamp == null) {
    return false;
  }

  return !incomingTimestamp.isBefore(lastAcceptedTimestamp);
}
