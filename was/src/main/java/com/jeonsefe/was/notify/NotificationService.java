package com.jeonsefe.was.notify;

import java.net.InetAddress;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import com.jeonsefe.was.dataaccessor.ApplicationDao;
import com.jeonsefe.was.dataaccessor.ListingDao;
import com.jeonsefe.was.entity.Application;
import com.jeonsefe.was.entity.Listing;
import com.jeonsefe.was.entity.ResultStatus;
import com.jeonsefe.was.entity.Verdict;

@Service
public class NotificationService {

    private static final Logger log = LoggerFactory.getLogger(NotificationService.class);

    private final ApplicationDao applicationDao;
    private final ListingDao listingDao;
    private final String server = hostname();

    public NotificationService(ApplicationDao applicationDao, ListingDao listingDao) {
        this.applicationDao = applicationDao;
        this.listingDao = listingDao;
    }

    /** 지시서 5-6: 로그만 남긴다 (실제 문자·메일 발송은 범위 밖) */
    public void send(Long applicationId, String message) {
        log.info("EVENT NOTIFY at={} server={} app={} message={}",
                System.currentTimeMillis(), server, applicationId, message);
    }

    /** 지시서 5-6. 신청이 없으면 null */
    public ResultStatus findResult(Long applicationId) {
        Application app = applicationDao.findById(applicationId);
        if (app == null) {
            return null;
        }
        Listing listing = listingDao.findById(app.getListingId());
        Long confirmed = listing.getConfirmedApplicationId();
        if (applicationId.equals(confirmed)) {
            return ResultStatus.CONFIRMED;
        }
        if (app.getVerdict() == Verdict.FAIL || confirmed != null) {
            return ResultStatus.FAILED;
        }
        return ResultStatus.WAITING;
    }

    private static String hostname() {
        String h = System.getenv("HOSTNAME");
        if (h != null && !h.isBlank()) {
            return h;
        }
        try {
            return InetAddress.getLocalHost().getHostName();
        } catch (Exception e) {
            return "unknown";
        }
    }
}
